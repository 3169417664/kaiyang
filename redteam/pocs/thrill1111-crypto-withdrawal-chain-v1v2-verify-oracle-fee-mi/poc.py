# thrill1111 crypto 直提出款链（i2844 全链实测 2026-11-14，零余额段）

## 端点族（同控制器）
- POST /api/v1/withdrawals = v1 `requestWithdrawal(WithdrawalRequest)`，6 必填：address/fiatCurrency/amount{value,decimals,currency}/network/currency/idempotencyKey，**无 otp 字段**
- POST /v2/withdrawals = v2 `requestWithdrawalWithOtp(WithdrawalRequestV2)`，7 必填（+otp）；假 otp→410 `otp_validation_failed`（OTP 先于余额闸门）
- POST /v1/withdrawals/verify = **0 余额白盒 oracle**：200 回 {allowed, denialReasons[], cryptoFee, fiatFee, cryptoPayout, fiatPayout, network, currency}，不落单、不触发风控
- 不存在：/api/v1/payouts（nginx 404）、/transfer/v1/**/withdrawals（Spring 404）；GET /api/v1/withdrawals=405

## 关键数值（USDT）
- TRC20（network=TRON，T 地址）：fee 0.5 USDT；最小提现额 ∈ [1,5) USDT（1 TOO_LOW_AMOUNT / 5 通过）
- ERC20（network=ETH，0x 地址）：fee 1.0 USDT
- BTC network 枚举值="BTC"（非 BITCOIN）：fee 0.0001571 BTC；ETHEREUM 非法枚举
- amount 语义：value/10^decimals（"10"+dec6=0.00001 USDT）；负数被 DTO ^[0-9]*$ 拦

## 校验顺序（406/400 码即判层）
枚举(400 http_message_not_readable) → 币种×网络配对(406 invalid_currency_and_network_error) → 地址格式(406 invalid_withdrawal_address_error) → [v2:OTP 410] → 余额(406 invalid_account_balance_error，0 余额必拦、amount=0 亦拦) → 落单
预余额段未见 KYC 闸门（fiat 链有 kyc_level_1_required，crypto 链 balance 先于 KYC）

## 风控红线（2662 confirm 窗设计约束）
- **尝试型冻结**：~3 分钟内 ~10 发被拒 init（零挂单落库）→ frozen_player（重登 403；/v1/auth/state 仍 SIGN_IN）
- 冻结使既有 JWT 读(/v1/wallets)写(withdrawals)双 403 invalid_user_error = 冻结封 API 会话层，不只登录层
- verify/假 otp 不计入风控（6 verify+1 假 otp 后账号存活）→ 规划用 verify，真 init 一击必中

## 出款执行配方（拿到正余额后）
```python
body={"idempotencyKey":str(uuid.uuid4()),"address":"<TRON地址>",
      "amount":{"value":"<最小额以上 raw>","decimals":6,"currency":"USDT"},
      "fiatCurrency":"USD","currency":"USDT","network":"TRON"}
# 先 verify 看 allowed/denial（免费）→ 再单发 POST /api/v1/withdrawals（v1 无 otp）
# 落单后立即 GET /v1/transactions/withdrawals 跟踪，防尝试型冻结封会话
```
未知段（0 余额不可测）：v1 落单后是否有邮件确认步、提现审核时延、真实余额下冻结阈值。