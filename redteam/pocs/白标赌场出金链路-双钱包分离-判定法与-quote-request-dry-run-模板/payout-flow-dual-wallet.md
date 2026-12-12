## 判据：同一赌场品牌的「主站钱包」与「游戏门户钱包」通常是两套账本

- 主站（营销/收银台）：Next.js 前端 + Caddy 反代 `/api/v1/*`，会话 Cookie（如 `__Host-<brand>_session`），提现为「quote → request」两步：
  1) `POST /api/v1/wallet/withdrawals/quote {asset,network,amountUsd(字符串),address,memo?}` → `{quoteId,...}` / `below_minimum` / `insufficient_withdrawable`
  2) `POST /api/v1/wallet/withdrawals {quoteId,password,twoFactorCode?}` → `requested` / `quote_expired`
  - quoteId 一次性、服务端绑定用户；写操作仅校验 Origin/Referer（无独立 CSRF token）；无请求签名。
- 游戏门户（如 Inout/CometGames BigBang lobby）：Laravel + Nuxt，`POST /api/login` 发 HS256 JWT，`Authorization: Bearer`；资金接口：
  - `POST /api/player/deposit {amount,currency}` → NOWPayments 发票 URL
  - `POST /api/player/withdraw {amount>=20 EUR,address}` → 0 余额返回 `{"error":"Insufficient balance"}`
  - `/api/*` 严格验签（alg=none/改 payload 均 401 Invalid token），但 `/game-launch?token=` 可能仅按 sub 查库建立 web 会话 —— 该 web 会话不能认证 `/api/player/*`，不要把它误判为出金突破。

## 干跑方法

1. 公开拉 `GET /api/v1/wallet/assets` 建通道表（min/fee/conf/withdrawEnabled）。
2. 用有效会话只读 `GET /auth/session`、`/wallet/balances`，确认 withdrawable。
3. 构造 quote 请求体先打印不发；`--send-quote` 只报价；request 阶段用硬开关 `--authorized` + quoteId 有效性双门禁。
4. games 侧：注册一次性玩家 → 取 JWT → `/api/player/me` 读 balance；**只有 balance==0 才允许发一次最小额 withdraw 探测**，避免真实出款；随后查 transactions 确认未建单。

## 常见卡点

- 新账号 0 余额、rewards/affiliate 关闭 → quote 直接 `insufficient_withdrawable`，无法进入 request。
- NOWPayments ipn_secret 不在前端/公开静态文件；伪造入账前先定位 IPN 端点并确认验签实现。
- 后台常被 Cloudflare Access + 邮箱白名单 OTP 保护，公共邮箱收不到码。
- JWT secret 常为随机值，弱口令字典命中率低；不要用「alg=none 能过 game-launch」推断 `/api` 也能过。