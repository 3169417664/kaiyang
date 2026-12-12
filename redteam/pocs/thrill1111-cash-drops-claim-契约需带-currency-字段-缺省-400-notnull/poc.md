## cash-drops claim 完整契约（#2791 契约修正版）
POST /reward/v2/players/self/cash-drops
Headers: Authorization: Bearer <平台JWT>（v2/auth/login Set-Cookie token 取得）+ content-type: application/json
Body: {"code":"<明文code>","currency":"USD"}   （currency=USD 或 USDT 均实测通过校验层）

响应语义（实测 2026-11-14）：
- 缺 currency → 400 method_argument_not_valid {"errorCode":"NotNull","field":"currency","message":"must not be null"}（bean validation 层，#2791 旧契约只传 code 时 409 先行是因为 code 池未命中短路，勿照抄旧契约）
- code 不存在 → 409 {"errorCode":"cash_drop_code_not_found_error"}
- 命中有效 code → 200/201（未实测，无真 code）

## 配套配方
- 平台 JWT：POST /v2/auth/login {email,password} → 200 Set-Cookie token=<JWT ~2.6h>（curl_cffi chrome131 + 先 GET thrill1111.com/ 预热过 Fastly，trust_env=False）
- 出款（余额>0 后）：POST /api/v1/withdrawals {idempotencyKey:<uuid>,address:<TRON addr>,amount:{value:<raw>,decimals:18,currency},fiatCurrency:"USD",currency,network:"TRON"}（#2738/#2743 契约，加密出款不经 Praxis cashier）；零余额对照 406 invalid_account_balance_error

## 证伪条件
若服务端后续放宽 currency 为可选（传 {"code":...} 不再 400）或 claim 成功响应形态不同（非 200/201），以新实测为准更新本条。