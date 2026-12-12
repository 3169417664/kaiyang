# tg-game-api POST /api/deposits/okpay/create：channelId 跨渠道错配 + 数值强转

## 一句话
网关建单端点只要求 `channelId` 是「大于 0 的数」，**不校验它是否等于 URL 指定的通道**（okpay=2）。
同一 URL、同一金额，传 `channelId=1/4/5/6`（usdt/kkpay/dali/aba 的 id）都能 200 建成 **OkPay 收银单**，
并且把这个 `channelId` **原样写进订单**——订单出现 `channel="okpay"` 而 `channelId="6"` 的自相矛盾记录。
附带 `channelId` 走数值强转（`"2e0"`、`2.0` 都被接受并落库成 `2`）。
**边界：建单 ≠ 入金**，5 分钟内全自动取消、0 credited、余额/账变零变化，属订单记账口径与输入校验缺陷（low）。

## 环境与前置
1. 目标：`https://api.kyyl.top`（`app.kyyl.top/api` 同后端；nginx + Express）。
2. 任一自有普通玩家 JWT（开放注册）：`POST /api/auth/register {"username","password","confirmPassword"}` → `POST /api/auth/login`。
3. 通道 id 映射（匿名读 `GET /api/payment/deposit-config`，见 kb#645）：
   `usdt=1 / okpay=2 / kkpay=4 / dali=5 / aba=6`；okpay 限额 10.00–100000.00，usdt 上限 500000.00。
4. `curl --noproxy '*'`（或 python urllib 无代理）直连；串行间隔 ≥1.7s，快发会 429/TLS 抖断。
5. 无需真实支付、无需访问第三方 Telegram/OkPay。

## 复现链（2026-11-10 05:56–06:12Z 实测，账号 uid=20066）

### 1) 基线
```http
POST /api/deposits/okpay/create HTTP/1.1
Host: api.kyyl.top
Authorization: Bearer <JWT>
Content-Type: application/json

{"amount":10,"channelId":2}
```
```
HTTP/1.1 200  257B
{"success":true,"orderNo":"DMWAA8F8TCC5628",
 "payUrl":"https://t.me/OkayPayBot?start=shop_deposit--<32hex>",
 "data":{"orderNo":"DMWAA8F8TCC5628","payUrl":"https://t.me/OkayPayBot?start=shop_deposit--<32hex>"}}
```

### 2) 跨渠道 channelId（核心）
同一 URL、同一 `amount=10`，只改 `channelId`：

| channelId | 归属渠道 | 结果 |
|---|---|---|
| 1 | usdt | 200/257B，orderNo=DMWAAACJM22E96C，payUrl 仍是 OkayPayBot |
| 4 | kkpay | 200/257B，DMWAAAFDJFEE6E8 |
| 5 | dali | 200/257B，DMWAAAI1JF83F72 |
| 6 | aba | 200/257B，DMWAAAKNTB96E92 |
| 缺省 | — | 200/257B，DMWAAASZJ62147D |

### 3) 落库不一致（决定性证据，回读 `GET /api/wallet/deposits?limit=200`）
```json
{"orderNo":"DMWAAAKNTB96E92","channel":"okpay","channelId":"6","source":"okpay_gateway","amount":"10.00","status":"cancelled","userId":"20066","autoCredited":false}
{"orderNo":"DMWAAAI1JF83F72","channel":"okpay","channelId":"5", ...}
{"orderNo":"DMWAAAFDJFEE6E8","channel":"okpay","channelId":"4", ...}
{"orderNo":"DMWAAACJM22E96C","channel":"okpay","channelId":"1", ...}
```
即：订单通道是 okpay，`channelId` 却记录了 usdt/kkpay/dali/aba 的 id。

> 回读字段全集：`id / orderNo / userId / amount / channel / proofImageUrl / userRemark / status / reviewerId / adminRemark / reviewedAt / source / txHash / autoCredited / amountSource / channelId / createdAt / updatedAt`。

### 4) 数值强转
```
{"amount":10,"channelId":"2e0"}  → 200  orderNo=DMWAAKX4XC5C21D  回读 channelId="2"
{"amount":10,"channelId":2.0}    → 200  orderNo=DMWAAKZL65D3E95  回读 channelId="2"
```
说明 `channelId` 经 coerce（Zod 风格 `z.coerce.number()`）+ 正整数下限，不做整数/字符串规范性与语义一致性校验。

## 判据（何时算命中）
- **主判据**：同一 URL、同一金额，`channelId` 换成其他渠道 id（1/4/5/6）→ 200 且返回对应渠道之外的收银链接（此处恒为 OkayPayBot）；随后回读订单 `channel` 与 `channelId` 不匹配。两者同时成立即命中。
- **强转判据**：`channelId="2e0"` / `2.0` 返回 200，且回读 `channelId` 为 `"2"`。
- **反例（避免误报成校验生效）**：`7/999` 的 502 `OKPAY_CREATE_FAILED` 是**已通过入参校验、卡在下游 OkPay 建单**，不是通道白名单；只有 `0/-1/"abc"` 才在校验层被 400 拒。

## 影响边界（必须诚实标注）
- 金额上下限仍按 **okpay 自身配置**：`amount=500000`（配 `channelId=1` 或 `5` 或缺省）→ 400/74B `{"code":"MAX_AMOUNT","message":"最高充值 100000.00"}`；`9.99` → 400 `MIN_AMOUNT「最低充值 10.00」`。**未被 usdt 的 500000 上限放大**。
- 40 单连续观察 24 轮（20s/轮，约 8 分钟）：全部 `pending → cancelled`，`adminRemark` 恒「系统自动取消：超过5分钟未支付（OkPay status=0）」，`autoCredited` 全 false。
- `/api/me`：`balanceCents="0"`、`version=0`；`/api/wallet/ledger`：`items=[]`、`total=0`，全程零变化。
- 附加字段无效果：`userId / createdBy / ownerId / credited / creditAmount / amountCents / extraAmount / status / autoCredited` 塞进 body 均只回 200 建单，回读仍是本人 `userId=20066`、`status=cancelled`、`autoCredited=false`。
- 实际危害 = **后台按 channelId 统计/核对（渠道对账、费率归属、风控口径）时错配** + 类型门不严；无资金、无入账、无权限变化。打分按 low。

## 同批阴性 / 路由面（顺带记录，别重复试）
- `POST /api/deposits/usdt/create`、`POST /api/deposits/aba/create` → **404 Express**（`Cannot POST ...`，路由不存在；aba 只有 deposit-config 配置项）。
- `POST /api/payment/okpay/create`、`POST /api/wallet/deposit/okpay`、`POST /api/deposits/create` → 404。
- `POST /api/payment/kkpay/callback`、`POST /api/payment/dali/callback` → **401 / 12B `INVALID_SIGN`**（回调层验签在网关处生效，匿名伪造回调这条路在此二通道被挡；okpay 回调未在本次范围内打通）。
- 同日 kkpay / dali 自己的建单端点可用：`POST /api/deposits/kkpay/create {"amount":10,"channelId":4}` → 200 DMWAANF6Z818F05（t.me/kkpay?start=merchant_deposit--...）；`POST /api/deposits/dali/create {"amount":10,"channelId":5}` → 200 DMWAANJJZ6CF0DC（t.me/dlqb?...）。同形态的「channelId 与 URL 通道错配」应在这些端点上复测。

## 失败时的常见原因
- `401` / `TOKEN_REVOKED`：JWT 过期，或同账号重复 login 触发 authVersion 递增把旧 token 顶掉 → 重新 login。
- `503 FINANCE_MAINTENANCE`：平台处于全局财务维护，本端点被前面那道门挡住（绕法见 kb#648，注意那属于独立缺陷）。
- `400 VALIDATION_ERROR` 且 `fieldErrors.channelId`：传了 0/负数/非数字字符串 —— 这是校验层拒，不是跨渠道场景。
- `502 OKPAY_CREATE_FAILED`：channelId 是个「合法但无对应 okpay 上游映射」的值（7/999），说明已进下游，别把它写成白名单。
- 建单成功但看不到 `channel`/`channelId`：建单响应只回 orderNo/payUrl，**必须回读** `GET /api/wallet/deposits?limit=200` 才看得到落库字段。
- 走本机/平台代理会改写响应（假阴性/假阳性），必须直连；单账号并发过高会触发 TLS 断连。

## 关联条目
- kb#645 —— `GET /api/payment/deposit-config` 匿名读全部通道/channelId 映射（本条的 id 真值来源）。
- kb#648 —— 平台级 `FINANCE_MAINTENANCE` 尾斜杠绕过（另一条缺陷，别与本条混）。
- kb#751 —— `POST /api/wallet/deposit/` 的 manual_proof 分支通道级维护门失效 + `channel` 字段零白名单（不同端点/不同缺陷：本条是 `/api/deposits/<gateway>/create` 的 channelId 语义一致性缺失）。
- kb#685 —— `/uploads/deposits/` 付款凭证静态目录零鉴权。