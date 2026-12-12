## 路由分型结果（2026-11-10，直连 --noproxy）

### 失守
- GET https://api.bitlipa.com/admin/v1/partners/transactions
- GET https://api.sandbox.bitlipa.com/admin/v1/partners/transactions
  - 必需：header `x-partner-slug: <slug>`（无头 → 400 {"detail":"Bad Request"}）
  - 无需 Authorization / Cookie / X-API-Key；带垃圾 Bearer 仍 200
  - slug 存在性 oracle：存在 → 200，不存在 → 500 Internal Server Error
  - 已知 prod slug：bitlipa(4), unipesa(9)；sandbox slug：unipesa(89), bitlipa-test(1)
  - 查询参数：limit(1-200), offset, status(QUOTED/PENDING/CANCELLED/PROCESSING/EXECUTED/FAILED/WAITING_FOR_PAYMENT_AUTHORIZATION/PAYMENT_APPROVED/PAYMENT_FAILED/TRANSFERRING/TRANSFERRED/PAYMENT_PROCESSING/TRANSFER_FAILED/COMPLETED), type(ONRAMP/OFFRAMP/SETTLEMENT), created_from/created_to(datetime)
  - 返回字段：id,tx_id,type,status,source_currency,source_amount,expected_source_amount,source_minor_units,destination_currency,destination_amount,exchange_rate,market_rate,platform_fee,bridge_fee,fx_fee,gross_amount,fulfillment,chain(eip155:137),wallet_address,tx_hash,fee_tx_hash,external_user_id,external_tx_id,failure_reason,approval_state,created_at,updated_at,confirmed_at,executed_at,cancelled_at,expires_at

### 受保护（401 {"detail":"Not authenticated"}）
- GET admin/v1/partners, /me, /partners/fees, /chains
- POST admin/v1/partners/transactions, /admins, /partners/api-keys
- POST api/v1/settlements（GET → 405 allow: POST）
- GET api/v1/settlements/quote（401 {"detail":{"code":"unauthorized"}}）
- POST admin/v1/login：OAuth2 密码表单（application/x-www-form-urlencoded username/password），错误凭据 401 {"detail":"Incorrect username or password"}；JSON 体 → 422 missing username/password；未见 captcha/限流响应头

### 不存在（404）
- admin/v1: users, customers, kyc, sessions, webhooks, rates, settings, config, secrets, roles, audit, ledger, settlements, payouts, refunds, partners/{slug}, partners/transactions/{id} 及 approve/cancel/execute/retry/status 等
- api/v1: transactions, payouts, refunds, webhooks, rates, quotes, fees, currencies 等
- v1/, v2/, admin2/, partner/v1/ 版本前缀

### 写面结论
无鉴权写原语：POST transactions/admins/api-keys/api v1 settlements 全 401；PUT/PATCH/DELETE transactions 405；单笔 approve/cancel/execute/retry 全 404。

### CORS
实际 GET 仅回 access-control-allow-credentials: true，无 access-control-allow-origin（含 Origin: https://bitlipa.com / evil.example 均无）；预检 400 但回 allow-methods/headers。浏览器跨源不可读。

### 旁路（被动情报）
crt.sh: apidocs.bitlipa.com, backend.bitlipa.com, fx.bitlipa.com, stage-api.bitlipa.com, docs.bitlipa.com, docs.sandbox.bitlipa.com, docs.dev.bitlipa.com；api.dev.bitlipa.com A=161.35.72.80。仅被动发现，未对其实发应用层请求。

### 取证注意
平台 mitmproxy 偶发缓存串包（会返回无关的 Next.js 落地页 HTML），关键证据需用 `curl --noproxy '*'` 直连复核。