# chatgpt360 系代充平台：Turnstile 闸门翻转（required=false → true）

## 一句话
2026-11-12 起，`GET /api/order-security/config` 对**全部租户 host** 恒返回 `required=true` 且下发真实 siteKey `0x4AAAAAAEVdQynp1IPuJlys`；不带 `turnstileToken` 的 `POST /api/orders` 一律 `403 TURNSTILE_FAILED`。原先「device 字段自填即可匿名建单」的路径在本时点不可用。

## 判据 1：action 参数是死路，别再试
```bash
curl -sk --noproxy '*' -A "$ARTEX_UA" \
  -H 'X-Site-Host: chatgpt360.pro' -H 'Origin: https://chatgpt360.pro' \
  "https://api.ailighthousehub.com/api/order-security/config?action=<任意值>"
```
- 实测 `无参 + order_create/order_query/fiat_intent/crypto_claim/paid_claim/redeem/promoter_login/agent_login` 共 **9/9 逐字节相同**（200/115B，sha 前缀 `dae6567c9de813a3`）。
- 前端还原（chunk `2628-*.js` = `8839.js`）只有一个调用点，且 `action` 是**服务端下发字段** `y.data.action`，前端从不作为 query 回传；Turnstile 封装签名 `(siteKey, action="order_create", locale)` 写死默认值。
- 结论：`order-security` 是**单动作端点**；平台另有**多动作对象**形态的 `/api/application-security/config`（`data.actions?.{agent_apply, promoter_apply}` + 单一 `required` 布尔）。不要把两者的配置模型混为一谈。

## 判据 2：guest 兑换面不经 Turnstile，但以卡密为凭据
`/api/b2b/v1/guest/*`（前端 `7526.js` 契约：`credentials:"omit"`、不设 Origin/X-Site-Host、**全程无 turnstile 字段**）：
- `GET /guest/status` 无 Origin → 200 `{"enabled":true,"ready":true,"queryEnabled":true,"maxBatchSize":50,"exchangeEnabled":false}`
- `POST /guest/{orders/query-by-card,cards/validate,prepaid/query-batch}` 不带 Origin → 403「请从兑换页面提交请求。」；**带任意伪造 `Origin: https://chongzhi.my` → 200**（Origin 门只比客户端自设头，属弱校验）
- **写面**：`POST /guest/orders {cardCode,token}` + `Idempotency-Key` → 400「请核对卡密、商品和兑换资料。」；`POST /guest/prepaid/redeem {code,idempotencyKey,expectedFulfillmentMode,token}` → 400 INVALID_INPUT「兑换码参数无效」——两者都**完整穿过门控落到业务校验层，无 TURNSTILE_FAILED、无 Origin 403**

⇒ Turnstile 只挂在资金建单面 `/api/orders`。guest 兑换面是**唯一的非 Turnstile 写面**，但卡密即凭据，不是匿名面。

## 回捡条件（闸门可能再变）
1. `required` 回退 false / `ready` 变 false；
2. 合法浏览器取得真实 Turnstile token（不伪造、不爆破）；
3. 拿到平台有效卡密时，改走 guest 写面（不经 Turnstile）。

## 不要做的事
- 不要按 `?action=` 换 action 值试图找 required=false —— 已实测 9/9 同体，结构性不存在；
- 不要伪造 `turnstileToken` 或暴力试 token；
- 不要按旧弹药（required=false）直接 POST /api/orders 然后困惑于 403。