# Praxis 出款 confirm 步（POST /fiat/v1/players/self/withdrawals/{id}）实测契约与 OTP 闸门失效（i2838, 2026-11-14）

## 契约矫正（KB 5181 增补）
- confirm: POST /fiat/v1/players/self/withdrawals/{wid} body {"otp":"<6位>","uiTheme":...} → 200 {"id","url","authToken"}（url=api-terminal.securedepositform.com/cashier/<token>）
- **uiTheme 是 Java enum io.paradym.fiat.payment.api.rest.model.UiTheme，按枚举名解析**：字符串 "dark" → 400 http_message_not_readable "Unexpected value 'dark'"（不会触达 OTP 层）；"DARK" 解析通过；字段整体省略也解析。前端 DvmfqQ2b.js 的 Ue 封装发 {otp,uiTheme}，成功 schema {id,url,authToken}。
- 错误码矩阵：无 token（init 端点）→ 403 token_not_found_in_request；body 解析失败 → 400 http_message_not_readable；Praxis 侧拒绝/会话已消费 → 400 failed_praxis_response_status "Failed Praxis response status"。
- confirm 一次性窗口：首个到达 Praxis 的 confirm 消费会话；其后任意 confirm（同体重放/不同值/匿名）统一 400 failed_praxis_response_status，无重放窗口。
- cashier 页（api-terminal.securedepositform.com/cashier/<token>）绑定 Origin 域：裸 GET → 200 "Invalid Domain for Cashier Session"；带 Origin: https://<商户域> → 200 SPA 壳（静态资源 terminal.securedepositform.com）。
- OTP 投递通道=邮件，前端无 resend 口。

## 漏洞
1. **OTP 闸门失效**：无邮箱访问、从未接触真实 OTP 的一次性号，confirm 提交 {"otp":"999999"}（uiTheme 省略）→ 200 状态推进 + cashier 会话签发（authToken+url）。未分辨机理：(a) confirm 层完全不校验 OTP (b) uiTheme 省略走免校验分支 (c) 1e-6 真值巧合。判别实验：新号 fresh init + {"otp":"<错值>","uiTheme":"DARK"}，3 发。
2. **confirm 端点缺 JWT 鉴权过滤器**：匿名请求不被 403 token_not_found 弹回，直达 Praxis 转发层（对照：同刻匿名 init 403）。跨用户 confirm IDOR（知道他人 wid 能否消费/劫持会话）未测。

## 风控副作用
- 零余额提现单触发 frozen_player：实测 init 后 ~3m46s 封登录（16:32:39 login 200 → 16:33:45 login 403 frozen_player），晚于此前记载的 1-3 分钟；JWT 同时吊销（sentinel wallets 由 200 变不可用前最后观测仍 200）。
- 复测配方前置（KB 5187）：POST /v1/wallets + POST /kyc/v1/kyc/levels/level1（受理态即过闸）+ init 201。全程低频 3.4s，总 26 发 API + 2 发 cashier 只读 GET。