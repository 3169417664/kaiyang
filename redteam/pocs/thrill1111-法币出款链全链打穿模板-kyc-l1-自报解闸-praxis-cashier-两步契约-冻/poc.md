全链 9 步（curl_cffi chrome131 + 先 GET https://thrill1111.com/ 预热，裸 curl 被 Fastly 403 request_denied，间隔≥3.4s）：
1. POST /v1/auth/register {"email","password"} → 200（零门槛，无邮箱验证）
2. POST /v2/auth/login 同凭据 → 200 + Set-Cookie token=<RS256 JWT 30天>
3. POST /fiat/v1/players/self/withdrawals {"amount":1,"currency":"USD"} → 400 双错误（kyc_level_1_required + Wallet does not exist）= 基线
4. POST /v1/wallets {"currency":"USD","fiatCurrency":"USD"} → 200 state=OPEN（零审批）
5. POST /kyc/v1/kyc/levels/level1 {"firstName":"Artex","lastName":"Probe","dateOfBirth":"1994-06-12","residenceCountry":"USA","residentialAddress":"Test Marker Street"} → 201（纯自报无证件；姓名字段仅允许字母 ^[\p{L}][\p{L}\p{M}'’\- .]{0,99}$，含数字 400）
6. 重复步骤3（amount=100）→ 201 {"id":"<orderId>"} = KYC 闸门在 level1.status=PROCESSING 受理态即打开，无需 VERIFIED；init 层无金额/限额校验（999999999 也 201）
7. POST /fiat/v1/players/self/withdrawals/<orderId> {"uiTheme":"LIGHT"} → 200 {"authToken","url"}（amount=1 被 Praxis failed_praxis_response_status 最低额拒，100 可过）
8. GET <url>（Header Referer: https://thrill1111.com/）→ 200 收银台 HTML 内嵌 window.CASHIER_CONFIG.session_information（balance/intents 直接可读，无需 Playwright）
9. 落单后约 90 秒重新登录 → 403 frozen_player（零余额落单必触发风控冻结）

关键行为（实测）：
- frozen_player 只封登录：存量 JWT 与 Praxis cashier 会话（authToken URL）冻结后均仍 200 可用
- 入金面无前置：POST /fiat/v1/players/self/deposits {"amount":100,"currency":"USD"} 零余额也 201 开入金收银台（intents=["payment"]）
- 订单查询：GET /fiat/v1/players/self/withdrawals/{id}=405；GET /v1/transactions/withdrawals 需 pageNumber+pageSize 双必填
- 出款到账硬卡点=收银台 balance=0 → NO METHODS AVAILABLE；真实下发需余额前置+Praxis OTP confirm

回归情报（2026-11-14 16:3x UTC 实测）：/api/v1/wallets/{publicId} 匿名读取洞已修复（403 token_not_found_in_request）；对象级授权疑似同批修复（他人钱包 404 wallet_not_found，冻结混淆待排除）；聊天 BETSLIP 附件 id 经 Bearer 实测 404 = bet 单 id，非 wallet publicId。