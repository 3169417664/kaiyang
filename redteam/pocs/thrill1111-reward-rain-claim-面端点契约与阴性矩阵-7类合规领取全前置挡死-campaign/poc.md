# thrill1111 reward/claim/rain 面契约与阴性矩阵（2026-11-14 i2780 实测）

## 前置（同 KB 5175）
curl_cffi impersonate=chrome131 + trust_env=False（走代理时 BoringSSL 被 RST，必须直连）+ 同会话先 GET https://thrill1111.com/ 收 thrill-visitor-id。注册 POST /v1/auth/register {email,password}→200；登录 POST /v2/auth/login→200 Set-Cookie token=<JWT>（顶层 exp 仅 iat+300，登录后立即用）。

## 端点契约
- GET /v1/wallets?fiatCurrency=USD —— 余额基线（必带 fiatCurrency 否则 400）；POST /v1/wallets {currency} 建钱包
- GET /reward/v1/players/self/bonuses/schedule —— 全站发放时间表（daily 00:15Z/weekly/monthly）
- GET /reward/v1/players/self/accounts/rakebacks?fiatCurrency=USD —— rakeback 余额（零 wager 全 0）
- POST /reward/v1/players/self/accounts/rakebacks/claim（无body）→ 零wager 400 invalid_transaction
- POST /referral/v1/players/self/accounts/referrals/claim（无body）→ 无被推荐人 200 []
- POST /reward/v1/players/self/loss-back-requests（无body）→ 新号 406 disabled
- POST /reward/v1/players/self/partials {desiredParts} → 零XP 406 invalid_partial_terms
- POST /reward/v2/players/self/cash-drops {code,currency} → 409 cash_drop_code_not_found_error；错误码族：limit_error/invalid_code/code_already_used/requirements_not_met/kyc_level/not_referral/unsupported_currency/revoked（站方独立一次性码，与 referral code 不同池）
- GET /transfer/v1/players/self/rains/properties → {minAmount:10 USD, maxAmount:2500, 2-25人}；rain 接收=服务端按 RAIN system message toUsernames 自动入账，无 claim API；发起需 ≥10 USD 余额
- POST /reward/v1/players/self/vip/transfers/{uuid}/acceptances → 跨用户被 (transferId,playerId,status) 组合键挡（404 回显完整键）；DELETE 同路径=拒绝
- GET /referral/v1/referral-campaigns → 懒创建 Default Campaign {commission:10, currentCode:"<publicId前8位大写>-<注册epoch>"}——code 可由 #2766 名册推导
- POST /referral/v1/referral-campaigns/{id}/codes {code} → 201 挂明文自选 code（配额按玩家计）；PUT /{任意不存在uuid} 恒 204 空操作

## 阴性结论（2026-11-14 复核有效）
7 类合规零成本领取（rakeback/referral/lossback/partials/cash-drop/rain/vip-transfer）全部被业务前置挡死，零余额新号无一条能把 0E-18 变正。提现直通条件=任一钱包 balance>0 后 POST /api/v1/withdrawals（KB #2738 契约）。

## 证伪条件
若某账号达成 wager/referral/XP 门槛或拿到有效 cash-drop code，上述对应端点即为直接入账口；若 Fastly 缓存策略变化（带认证 GET 不再入缓存），匿名 200 波动消失。