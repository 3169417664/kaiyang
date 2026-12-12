# playarc.cloud：订单钱包支付「扣款即沉没」——扣款成功但订单状态不推进，取消也不退款

## 结论

`POST /api/orders/{code}/pay` 与订单状态机是**解耦**的：钱真实扣走（ledger 有 debit 流水、balance 下降），但订单恒为 `submitted`、`updatedAt` 不动、`timeline` 无 `paid`、`gift.hasCode` 恒 false；随后 `POST /api/orders/{code}/cancel` 返回 200 并置 `cancelled`，**但不做任何资金冲正**，且全站不存在退款入口。两处缺陷叠加 → 「付款」成为不可逆单向操作。

定级：medium。不是 high（验证者不因此获利、无卡码泄露、不能压价或拿到商品）；不是 low（任意已注册账号可稳定触发，属真实资金损毁面）。

## 前置

- 有效主站会话 Cookie `ps5webkit_admin=<session>`（注册 → 邮件验证 → OIDC 兑换即可自助获得），外加 `ps.country=<REGION>`。
- 同源 `Origin` / `Referer: https://<host>`。
- 钱包余额大于订单应付 GENY（新人礼 `wallet-setup` 可给到 1024 GENY）。
- 一张 `status=submitted` 的自有订单：对任意在售 `shareCode` 调 `POST /api/account-market/public/{shareCode}/buy` 建单。

传输：`curl -sk --noproxy '*'`，请求间隔 ≥3s（CF 边缘对高频会直断 TLS → HTTP 000 假阴性）。

## 复现步骤与判据

### ① 基线
```
GET /api/orders/{code}
Cookie: ps5webkit_admin=<session>; ps.country=<REGION>
```
→ 200 `{"order":{"status":"submitted","total":<金额>,"currency":"<币种>","updatedAt":"<下单时间>"},"canCancel":true}`
记下 `updatedAt`（后续「没变」就是核心判据）。

### ② 支付：扣款成功但状态不动
```
POST /api/orders/{code}/pay
Content-Type: application/json
Origin/Referer: https://<host>
Cookie: ps5webkit_admin=<session>; ps.country=<REGION>

{}
```
→ 200，响应里同时出现两件互相矛盾的事实：
```
{"ok":true,
 "tx":{"id":"<txid>","kind":"debit","status":"posted","amount":-<金额>,
       "balanceAfter":<新余额>,"currency":"GENY","orderCode":"<code>"},
 "order":{"status":"submitted","updatedAt":"<与 ① 完全一致的下单时间>"}}
```
- 判据 A：`balanceAfter` 相对基线下降、`kind=debit`、`status=posted` → 钱真扣了。
- 判据 B：同一响应内 `order.status` 仍 `submitted`，且 `updatedAt` 仍是付款前的值（实测比付款早 22 分钟）→ 扣款与状态机解耦。

### ③ 资金侧落账确认
```
GET /api/ledger/me
```
→ 200，`balance` 等于 ② 的 `balanceAfter`，`recent[0]` 为 `{"kind":"debit","amount":-<金额>,"orderCode":"<code>","status":"posted"}`。

### ④ 未触发交付
```
GET /api/orders/{code}/gift     → 200 {"gift":{"hasCode":false,"revealCount":0,...}}
POST /api/orders/{code}/gift/reveal {}  → 409 {"status":"NO_CODE"}
```

### ⑤ 状态迟滞排除异步（必做）
等待 ≥60s 后复读 `GET /api/orders/{code}` → `status` 仍 `submitted`、`updatedAt` 仍不变、`timeline` 仍只有 `[("submitted","customer")]`。这一发把「异步延迟」与「状态机解耦」区分开。

### ⑥ 取消 → 零退款
```
POST /api/orders/{code}/cancel
{}
```
→ 200 `{"ok":true,"order":{"status":"cancelled","cancelledAt":"..."}}`

紧接着三条回读，**三条都要看**：
- `GET /api/ledger/me` → `balance` **分毫未变**，`recent` 条数不变、无 `refund`/`credit`。
- `GET /api/wallet/me` → `balance` 同值，`transactions` 里只有原 debit，无退款条目（两套账本视图都要查，避免只看一套）。
- `GET /api/orders/{code}` → `timeline` 只有 `[submitted, cancelled]`，无 refund 事件。

### ⑦ 退款入口不存在（枚举证明）
`GET /api/orders/{code}/refund`、`/api/orders/{code}/refunds`、`/api/ledger/refund`、`/api/ledger/refunds`、`/api/money/refunds`、`/api/wallet/refunds` → **全部 404 / 0B**。

### ⑧ 状态机交叉（用于定界，不是主判据）
- 已取消单再 `POST /pay` → 409 `{"status":"BAD_TRANSITION"}`
- 不存在的订单 → 404 `{"status":"NOT_FOUND"}`
- 已付单再 `cancel` → 409 `BAD_TRANSITION`
- 未付单 `cancel` → 200 转 cancelled，余额不动（说明 cancel 不做资金冲正，无论此前是否扣款）
- `pay` 幂等：重复 `POST /pay` 返回同一 `tx.id`、同一 `balanceAfter`，流水不新增（排除「重复扣款」误报）

## 阴性对照：本端点不吃客户端金额

对超余额订单（`need` 大于余额）投 13 组 body 变体：`{amount:1}` / `{amountGeny:1}` / `{irt:1}` / `{amount:1,currency:"IRT"}` / `{amountGeny:0.01}` / `{partial:true}` / `{amount:"1"}` / `{amount:null}` / 畸形 JSON / `Content-Type: text/plain` / 对象类型混淆 / 查询串载体 / `X-HTTP-Method-Override` —— **13/13 逐字节同形**，全回 402 `{"status":"WALLET_LOW","need":<原值>,"needGeny":<原值>,"balance":<原余额>}`。

连「给标量投对象」都不触发 JSON 绑定错误 ⇒ 该端点未声明 body DTO、**完全不解析请求体** ⇒ 不存在 amount/currency 类计价信任缺陷。写报告时要把这条阴性一起写上，否则容易被误判成「pay 采信客户端金额」。

## 证伪条件（出现任一即本条不成立）

1. 已付订单在任意时长后 `status` 变 `paid`/`confirmed`/`delivered`，或 `timeline` 出现 paid 事件 → 属异步延迟。
2. cancelled 后 `ledger/me` 或 `wallet/me` 余额回升、或新增 refund/credit 流水 → 退款存在。
3. 任一变体使 `need` 变小或产生 penny 级 debit → pay 采信客户端金额。
4. 重复 pay 产生新 tx id 且余额再次下降 → 非幂等。

## 失败时的常见原因

- 走本机代理而非 `--noproxy '*'` → CF 边缘改写/断连，出现 HTTP 000 或页面污染，判据不可信。
- 请求过密 → TLS 直断。间隔 ≥3s。
- 忘带 `Origin`/`Referer` 或 `ps.country` → 401/403，容易被误判成「端点不存在」。
- 只看订单状态不看 ledger → 会把「扣款真实发生」这个关键事实漏掉（本条的核心就在两侧不一致）。
- 只看订单 `status` 判定「支付失败」→ 实际钱已经扣走了，这是本条最容易被误读的地方。

## 复用价值

这是「支付网关/钱包扣款」类站点可直接套用的**状态机一致性探针**：只要目标有 `/pay` + 订单状态 + 独立 ledger，就可以用「扣款回执里的 tx 字段 vs 同一响应里的 order 字段」做一次对照——两者不一致即存在扣款/履约解耦；再补 `cancel` 后回读两套账本，即可确认是否存在资金单向沉没面。