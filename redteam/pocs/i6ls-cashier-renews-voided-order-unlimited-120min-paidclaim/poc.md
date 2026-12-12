# 订单已 voided 后收银台仍每次 GET 重签 120 分钟有效交易：收款与订单生命周期完全脱钩

## 0. 一句话结论

订单在 `paymentExpireAt` 到期后被系统置为 **`status=voided`**（终态），但第三方收银台 URL **不会失效**：之后每次 `GET /pay/submit/{tradeNo}/` 都以**该次访问时刻**为基准重新签出 `time_expire = 当前 + 120min` 的全新支付宝交易，`out_trade_no` 与 `total_amount` 原样沿用，**可无限次续命**。

而订单侧即便收到 `paid-claim`（返回 `success:true`）也**不会复活**：`status` 仍为 `voided`、`paidClaimedAt` 仍为空。

⇒ 形成「**钱可收、单不认**」的资金沉淀与对账断裂面：付款方在订单关闭后仍可完成支付，平台侧没有对应订单可履约。

## 1. 与其他条目的区别（先看，别当重复）

- **kb#28049**（同平台同网关）：证明「`time_expire` 120min > 订单 `paymentExpireAt` 30min」，但样本停留在 `pending_payment`，其边界明确写着「过期订单实际能否扣款未验证、未验证支付宝侧是否已 close 交易」。
- **本条是它的升级验证**：订单**已被系统判为 `voided`（终态）**，收银台仍然有效且可无限重签；并额外证否了 `paid-claim` 的复活能力。利用点从「有效期错配窗口」升级为「**订单终态与收款状态彻底解耦**」，危害级别从 medium 提到 high。

## 2. 前置条件

1. 匿名取得站点断言（约 600s TTL，同平台通用）：
   ```bash
   AS=$(curl -sS --noproxy '*' "https://api.<平台域>/api/content/site?host=<品牌站域>" \
        | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["siteAssertion"])')
   ```
2. 自建一笔 `SKU-CUSTOM` 未支付订单，拿到 `orderNo` / `lookupToken` / `paymentExpireAt`：
   ```bash
   curl -sS --noproxy '*' -X POST "https://api.<平台域>/api/orders" \
     -H 'Content-Type: application/json' \
     -H "X-Site-Host: <品牌站域>" -H "X-Site-Assertion: $AS" \
     -H "Origin: https://<品牌站域>" \
     -d '{"email":"<自有邮箱>","password":"<6位>","sku":"SKU-CUSTOM",
          "source":"<站点 source 值>","customAmount":"1001",
          "idempotencyKey":"<UUID4>","device":"pc","locale":"zh-CN"}'
   # 201：记 orderNo / lookupToken / payableAmount / createdAt / paymentExpireAt(=createdAt+30min) / highAmountPayment
   ```
3. **等到 `paymentExpireAt` 之后**（本实例 30 分钟），并用订单查询确认已置 `voided`：
   ```bash
   curl -sS --noproxy '*' "https://api.<平台域>/api/orders/<orderNo>?lite=1" \
     -H "X-Site-Host: <品牌站域>" -H "X-Site-Assertion: $AS" \
     -H "X-Order-Lookup-Token: <lookupToken>"
   # 期望：status="voided"、statusTime=关闭时刻、paidClaimedAt=null
   ```
4. 拿到收银台入口：
   ```bash
   curl -sS --noproxy '*' -X POST "https://api.<平台域>/api/orders/<orderNo>/fiat-intent" \
     -H 'Content-Type: application/json' \
     -H "X-Site-Host: <品牌站域>" -H "X-Site-Assertion: $AS" \
     -H "X-Order-Lookup-Token: <lookupToken>" \
     -d '{"method":"alipay_quick"}'
   # 200：gatewayQrContent=https://fe.i6ls.com/pay/submit/<tradeNo>/
   ```
5. 全程 `curl -sk --noproxy '*'` 直连（平台代理会 MITM，表现为 `000` / `SSL 562`）。
6. 建单写频控约 12 发 / 2min，遇 429 读 `retry-after`，不要并发。

## 3. 证据链（全程只读，不提交表单、不付款）

### ① 订单侧终态：voided

```
GET /api/orders/<orderNo>?lite=1
→ 200 / 1675B
status="voided"
paymentExpireAt="2026-11-12 08:40:04"
statusTime="2026-11-12 08:40:53"     # 关闭动作发生在 paymentExpireAt 之后 49s
paidClaimedAt=null
payableAmount="¥1001"
```

### ② 收银台第 1 次（订单已 voided 41 分钟）

```
GET https://fe.i6ls.com/pay/submit/<tradeNo>/      # 本机 09:21:13 CST
→ 200 / 3469B，HTML 只有自动提交表单：
   action=https://openapi.alipay.com/gateway.do
   app_id=2021004109694234   sign_type=RSA2
   biz_content={"out_trade_no":"<tradeNo>","total_amount":"1001.00",
                "subject":"自定义金额付款",
                "time_expire":"2026-11-12 11:21:13",     # = GET 时刻 + 120min
                "product_code":"FAST_INSTANT_TRADE_PAY", ...}
页面全文**无**「订单已失效 / 商户不可用 / 超限」提示，无订单号校验、无跳转分支。
```

### ③ 收银台第 2 次（3 分 46 秒后）→ 证明是每次重签，不是签名复用

```
同 URL 再 GET（09:24:59 CST）
→ 200 / 3499B
time_expire 变为 "2026-11-12 11:24:59"     # 随访问时刻前移 3m46s
其余字段（out_trade_no / total_amount / app_id / sign_type）全部不变
```

判据：**两次 `time_expire` 之差 = 两次 GET 的时间差**，且绝对值恒为 `GET 时刻 + 120min` ⇒ 每次访问都重新签名一笔全新的 2 小时有效交易，可无限次续命。

### ④ paid-claim 不复活（收款端可收、订单端不认）

```
POST /api/orders/<orderNo>/paid-claim
X-Order-Lookup-Token: <lookupToken>
body: {}

→ 200 {"success":true,"data":{"order":{..."status":"voided"...,"paidClaimedAt":null}}}
复核 GET ?lite=1：status 仍 "voided"、statusTime 未变、paidClaimedAt 仍空
```

⇒ `paid-claim` 对 voided 单只回成功语义，不推进状态机；若真有钱打进来，平台侧没有可履约订单。

## 4. 判据表

| 观测 | 含义 |
|---|---|
| 订单 `status=voided` 且 `paidClaimedAt=null` | 订单已是终态、系统不认付款声明 |
| 订单关闭后 `GET /pay/submit/{tradeNo}/` 仍 200 且出完整支付宝表单 | 收银台不做订单侧状态校验，收款入口与订单解耦 |
| 两次 GET 的 `time_expire` 之差 = 两次访问时间差，恒为 +120min | 每次访问重新签名，非一次性签名复用 → 可无限续命 |
| `paid-claim` 200 success 但 status/paidClaimedAt 不变 | 收款成功也无法让订单复活 → 资金沉淀/对账断裂 |

## 5. 边界（据实，不超卖）

- **未提交表单、未做真实支付**，因此「voided 订单付款后钱是否真被收走」**未以到账闭环**。已坐实的只有「订单关闭后收银台仍无限重签 2 小时有效交易、金额原样」这一契约断裂。
- 未验证支付宝侧是否在 `out_trade_no` 已被平台 close 的情况下拒付；若平台在置 voided 时同步 close 了支付宝交易，实际资金风险会降低 —— 这是下一步首要验证项。
- 未验证 120min 是否为该网关全局常量（本实例两个金额样本 1001 / 109 均一致）。

## 6. 失败时的常见原因

1. **没等到 voided 就去测** → 只能得到 kb#28049 的「有效期错配」，测不到「终态脱钩」。必须确认 `status=voided`。
2. **只 GET 一次收银台** → 无法区分「一次签名复用」与「每次重签」。必须间隔 ≥2 分钟再 GET，比较 `time_expire` 差值。
3. **拿 `paymentExpireAt` 当收银台过期时间** → 两者不同源（平台 DB vs 第三方 form 字段），必须分别读。
4. **走了 mitm 代理** → `000` / `SSL 562`，必须 `--noproxy '*'`。
5. **siteAssertion 过期** → 订单接口 401/403，TTL 约 600s，每轮重新取。
6. **漏 `X-Order-Lookup-Token`** → 订单级接口被拒；该 token 只在建单响应里给一次。
7. **把 paid-claim 返回的 `success:true` 当订单复活** → 必须回读 `status` / `paidClaimedAt`，它只回成功语义。