复现（直连，头：Authorization: Bearer <token>, check_agent: app_traffic, device: app, UA okhttp/4.9.3，不带 user-id/account-id）：
1) GET /v1/user/getUserInfo → 取 googleAuth、gaAuthTime（googleAuthStatus 恒 0，勿用作启用判据）
2) GET /v1/spot/balance/balances?businessType=SPOT → data.assets[].currency/usdt, availableAmount
3) GET /v1/user/getGoogleSecret → data.googleSecretKey
4) GET /v1/user/fa/getFaCheckItem?faBizType=101 → data.faCheckId（faItems 仅 validateItemType:2=google）
5) 用响应头 Date 校时，HOTP(SHA1,30s)=base32decode(seed) + counter=floor(ts/30)+off，off 试 0/-1/+1
   GET /v1/user/fa/getFaResult?faCheckId=<id>&faBizType=101&googleCode=<code>
结果：6 个 GA=1 老账户 8 个码全部 {"code":1306,"msg":"谷歌验证码错误"}。
判据：code=0 且 data.faResultId 才表示种子是当前生效种子；1306 = 待绑定新种子/错误码。
对照：13702 对 68562378806 重绑（bindGoogleAuth）后，新种子在 101 能拿到 faResultId = 真覆盖。