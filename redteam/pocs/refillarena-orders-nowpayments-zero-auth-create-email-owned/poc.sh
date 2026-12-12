# POST /api/orders/nowpayments 零鉴权建单（订单归属由 body.email 决定）

## 一句话
下单接口 `POST /api/orders/nowpayments` **完全不做身份校验**：不带任何 Cookie / Authorization
（甚至带垃圾 `Bearer aaa.bbb.ccc`）都返回 200，并生成**真实** order_id 与**可支付**的第三方支付链接。
订单归属由请求体 `email` 字段字面决定 —— 可以把订单塞进任意已注册账号的订单列表。

## 前置条件
- 无需任何账号、Cookie、Token
- 一个真实在售 `productId`（24 位 hex，从商品页或前端 bundle 取），`productQuantity` 取 1–9
- 直连（`--noproxy '*'`），走本机代理会污染结论

## 复现

```bash
B=https://<TARGET_HOST>
J='Content-Type: application/json'

# ---------------------------------------------------------------
# 1) 主判据：零凭据建单（注意：下面请求不带 Cookie、不带 Authorization）
# ---------------------------------------------------------------
curl -sS -D - -X POST "$B/api/orders/nowpayments" -H "$J" --data '{
  "cartItems":[{"productId":"<PRODUCT_ID>","productValue":"<VALUE_TEXT>",
                "productQuantity":1,"productType":"fixed","amount":null}],
  "email":"<BUYER_EMAIL>",
  "affiliateCode":null,"referrer":null,"region":"WW",
  "promoCode":null,"storeCreditUsd":0,
  "acceptedTerms":true,"termsVersion":"v1"}'
# 期望：HTTP/2 200
# {"message":"order created successfully",
#  "data":{"payment_link":"https://nowpayments.io/payment/?iid=<INVOICE>",
#          "invoice_id":"<INVOICE>","order_id":"<8位HEX>"}}

# ---------------------------------------------------------------
# 2) 对照：换成垃圾 Bearer 仍应成功（证明不是"恰好没带 token 才放行"）
# ---------------------------------------------------------------
curl -sS -X POST "$B/api/orders/nowpayments" -H "$J" \
     -H 'Authorization: Bearer aaa.bbb.ccc' --data @body.json
# 期望：同样 200 + 新的 order_id / payment_link

# ---------------------------------------------------------------
# 3) 订单真实落库（不是假响应）：零 Cookie 按 order_id 回读
# ---------------------------------------------------------------
curl -sS "$B/api/orders/<ORDER_ID>"
# 期望：200 + 完整订单对象
# {"_id":"...","order_id":"<ORDER_ID>","payment_amount_usd":<按 productId 定价>,
#  "payment_status":"pending","payment_gateway":"NowPayments",...}

# ---------------------------------------------------------------
# 4) 归属由请求体 email 决定（A/B 交叉，本条的定性核心）
# ---------------------------------------------------------------
# 4.1 用 Bearer A 建单，但 body.email 填 B 的注册邮箱 → 得到 order <OID_AB>
# 4.2 A 用自己的 Bearer 查：   GET /api/users/order-details?order_id=<OID_AB>  → 404 {"error":"Order not found"}
# 4.3 B 用自己的 Bearer 查：   GET /api/users/order-details?order_id=<OID_AB>  → 200 [{"status":0,
#        "productId":"<PRODUCT_ID>","cards":[],"message":"Order not ready yet, please contact us"}]
# 4.4 反向再做一遍（Bearer B 建单、email 填 A）→ A 200 / B 404
# 4.5 阴性对照：不带任何凭据查 order-details → 401 {"error":"Unauthorized"}

# ---------------------------------------------------------------
# 5) 同族网关各测一次（共用同一套 cartItems 处理）
# ---------------------------------------------------------------
# POST /api/orders/mix      POST /api/orders/kucoin
# 若某一网关 401/403 而 nowpayments 200，说明是单路由漏挂，如实记录差异
```

## 判据（必须同时成立）
1. **零凭据**（无 Cookie / 无 Authorization）POST 建单返回 **200**，响应里带
   `order_id` + `payment_link`（第三方托管支付的可支付链接，不是占位串）。
2. 该 order_id 能用零凭据 `GET /api/orders/<id>` 读出完整对象（金额、状态、网关）——
   证明订单**真实落库**，不是前端造的假响应。
3. **归属交叉**：用 A 的身份建单、body.email 填 B，则只有 B 的会话能在
   `/api/users/order-details?order_id=` 命中，A 404；反向成立。
4. **阴性对照**：不带凭据查 order-details → `401 {"error":"Unauthorized"}`。
   这一条很关键：它证明「鉴权门是存在的，只是建单侧没挂」，避免定级成"全站无鉴权"。

## 边界（不要误升级，本条的已知天花板）
- `pending` 订单的 `cards` 恒为空（回 `"Order not ready yet, please contact us"`）⇒ **没有拿到卡**。
- 已交付订单按 email 字面归属，用任意自有账号查一律 404 ⇒ **无法凭 order_id 读取他人已交付的成品卡**。
- 支付回调面此前已证否（只有严格验签的 `/api/webhooks/stripe`）⇒ 不能伪造支付通知。
- 结论只能记为「免注册批量建单 + 订单归属可指定」，**不是零元下单，也不是直接获卡**。
  要升级必须先拿出：可支付金额低于真实单价，或订单被置为 paid/delivered。

## 常见失败原因
- **400/500**：`cartItems` 缺 `productType` / `acceptedTerms` / `termsVersion`；或 productId 不在售。
- **404 / 返回 HTML**：打到了前端 SPA 兜底 —— 检查是否漏了 `/api` 前缀、Host 是否命中主站。
- **401/403**：该路由已补鉴权（已修复），本条不成立；先重测步骤 2 的垃圾 Bearer 分支。
- **订单查询 404**：`order-details` 侧的归属按 email 字面比较，先确认 body.email 与该账号注册邮箱
  完全一致（大小写/别名邮箱都会不匹配）。
- **拿到 payment_link 但打不开**：第三方托管支付链接有有效期，过期需重新建单。

## 关联条目（同站，避免重复投入）
- 订单详情零凭据跨账号读（IDOR）：`/api/orders/{order_id}` —— 本条提供"无需任何身份即可造出合法
  order_id"的前置，两者可串成一条完整链路。
- 下单接口"描述跟客户端走、定价跟 productId 走"：同端点，但需会话，且金额/状态不可篡改。
  与本条（建单侧无鉴权）是**不同缺陷**，勿混记。