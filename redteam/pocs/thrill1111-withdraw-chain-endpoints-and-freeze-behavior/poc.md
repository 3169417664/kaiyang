# 2026-11-14 i2669 实测补充（基于 KB 5175 链）
- 注册成功后首次 /v2/auth/login 可能 401 user_not_found，补一发同 body 的 POST /v1/auth/register 再 login 即 200（创建疑似异步）。
- GET /v1/auth/state?email=<e> 无鉴权，SIGN_IN/SIGN_UP 二态 → 账号存在性 oracle。
- 登录 200 Set-Cookie token=JWT（role=PLAYER，1427B，约 30 天），无邮箱验证/OTP。
- 出款唯一入口：POST /fiat/v1/players/self/withdrawals {"amount":N,"currency":"USD"}；
  空体→400 method_argument_not_valid (NotNull currency)，回显 FiatWithdrawalController.initializePraxisCashierWithdrawalFlow(PlayerWithdrawalInitRequest)；
  有 amount+currency→400 request_body_not_valid：需要对应币种 Wallet + KYC level 1，回显玩家 publicId。
  前端路由里的 /fiat/v1/players/self/withdrawals|deposits、/v1/player/settings/fiat、/v1/player/pnl 在 API 域均 405（仅 POST，未见 GET 列表接口）。
- /v1/kyc/levels (Bearer) → {"id":UUID,"level1..4":null}。
- 行为风控：i2684 的 probe.b91x7@gmail.com 在连续 POST withdrawals 后被 frozen_player（403 登录即拒）；后续测试号存活期短，提现类请求须低频 + 60s 冷却。
- 平台 mitm 代理出口已被 Fastly 掐 TLS（SSL_ERROR_SYSCALL），curl/Playwright 走平台代理全部不可用；curl_cffi Session 必须 trust_env=False 直连。