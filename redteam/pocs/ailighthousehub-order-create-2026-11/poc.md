# api.ailighthousehub.com 建单契约（2026-11-12 实测）

## 1. 建单请求（唯一可用形态）
```
POST https://api.ailighthousehub.com/api/orders
X-Site-Host: chatgpt360.pro
X-Site-Assertion: <GET /api/content/site?host=chatgpt360.pro 的 data.siteAssertion，174B，约10min TTL，每次现取>
Origin: https://chatgpt360.pro
Referer: https://chatgpt360.pro/buy
Content-Type: application/json

{"email":"<自控邮箱>","password":"<6位数字>","sku":"SKU-WARRANTY","listingId":"<LIST-xxxxxx>","quantity":1,"device":"pc","source":"chatgpt360.pro-web/<LIST-xxxxxx>","locale":"zh-CN","idempotencyKey":"<uuid4>"}
→ 201 / 1628B
```
关键点：
- **sku 恒为占位符 `SKU-WARRANTY`**。`GET /api/products/listed` 的 52 条 listing 里展示的 sku（如 `CHATGPT-GO-M`）喂进建单接口一律 `400 INVALID_INPUT「商品 SKU 不合法。」`——商品码与建单码是两套命名空间。
- `listingId` + `source=<site>-web/<listingId>` 才决定真实商品与价格（LIST-000028 → 「ChatGPT Go 代充（月付·有质保）」¥109）。
- 频控：IP 桶，429 回 `retry-after`（实测 1289~1317s ≈ 21 分钟，with-host 与 nohost 两通道**共用同一桶**，换 Host/省略头无效）。按 retry-after 串行排期，别换 IP 硬闯。
- 建单响应 36 键，含 `lookupToken`（12 位 hex）、`fulfillment`、`redeemCode`、`paymentExpireAt`、`fiatPaymentMethods[]`；**不含** `deliveryType`、`prepaidBatchId`、`listingId`。

## 2. 交付语义（负面情报，核心）
`extra.delivery` 只有 recharge(27) / account(21) / team_seat(3) 三值，**但它在 listing 层只是标签，不映射到 fulfillment 路由**：
- LIST-000028（`extra.delivery=recharge`）建单瞬时：`fulfillment={"route":"manual_fallback","status":"awaiting_payment","deliveryKind":"code","deliveryAvailable":false}`，`prepaidBatchId` 键不存在。
- SKU-WARRANTY/LIST-000061 基线：`{"route":"manual","status":"manual_pending","deliveryKind":"code","deliveryAvailable":false}`。
- 差异仅在 route/status 字面（manual → manual_fallback、manual_pending → awaiting_payment），两者都属 manual 系；`deliveryKind`、`deliveryAvailable`、`prepaidBatchId` 完全一致。
- 同 listing 历史单 YLJ2611121048249265 逐字段同形 → 稳定可复现，不是偶发。

## 3. redeemCode 是占位不是交付物
建单响应即下发 `redeemCode: "LIGHT-XXXX-XXXX"`（如 LIGHT-C3WL-7EMK / LIGHT-U3GH-QEKP），但 `GET /api/orders/{orderNo}?lite=1` 回读时**已被清空为 ""**，且 `deliveryType` 只在回读侧出现（值 = listing 的 extra.delivery，如 "recharge"）。两个 reveal 恒业务层空：
- `POST /api/orders/{orderNo}/prepaid-cards/reveal {}` → 404/100B `{"code":"CONTENT_NOT_FOUND","message":"该订单没有充值兑换码。"}`
- `POST /api/orders/{orderNo}/deliveries/reveal {}` → 404/109B `{"code":"CONTENT_NOT_FOUND","message":"该订单暂无可领取的交付内容。"}`

## 4. 结构性成因：该 listing 零批次
`GET /api/prepaid/batches?listingId=LIST-000028`（零凭据，带不带 host/assertion 都 200/38B）→ `{"batches":[]}`。全站抽样 8 个 listing 亦全空 ⇒ `deliveryAvailable=false` 是「路由未进自动履约」+「prepaid 批次零库存」双重成因，单靠建单/申报付款无法翻转。

## 5. 前端守卫（判据来源，可用于别的同类站）
- `canReveal = fulfillment.deliveryAvailable && fulfillment.status === 'available'`；`if (!f || f.route === 'manual') visible = false`（直接无领取入口）。
- `prepaidBatchId` 非空时走另一套：`canReveal = status ∈ [pending_ship, shipped, charging, completed]`。
- 文案分支：`route==='manual_fallback' && status==='awaiting_payment'` → 「付款到账后安排发货」；`manual_fallback/manual_pending` → 「本单由客服人工交付」。

## 6. 结论
把 `extra.delivery=recharge` 当作「自动履约」是误读：建单瞬时 fulfillment 与 manual 型同族同形、prepaidBatchId 恒空、两个 reveal 恒 CONTENT_NOT_FOUND。要判某站是否有自动交付，只看建单/回读响应里的 `fulfillment.route` 是否出现 auto/auto_* 以及 `prepaidBatchId` 是否非空、`deliveryAvailable` 是否 true——不要看商品页的 delivery 标签。