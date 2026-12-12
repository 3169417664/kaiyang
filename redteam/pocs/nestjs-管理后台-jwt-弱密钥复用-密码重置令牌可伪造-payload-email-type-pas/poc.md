## 原理
后台 `/api/v1/admin/auth/reset-password` 的重置令牌是 HS256 JWT，复用全局 JWT 密钥（本目标为弱值 `supersecret`）。服务端校验链：HMAC 验签（失败/错误密钥 → 400 "Invalid reset token"；TokenExpiredError → 400 "Reset token has expired"）→ 检查 payload.type 字符串 → 按 payload.email 查 Employee → 改密。payload 不需要员工 UUID，也无一次性 nonce / DB 令牌绑定，故可离线伪造。

## 关键 payload
```json
{"email":"admin@wulfcasino.com","type":"password-reset"}
```
- type 必须精确为 `password-reset`（连字符）；`password_reset` / `passwordReset` / `reset-password` / `resetPassword` / `RESET_PASSWORD` 等 40+ 变体全部 "Invalid reset token"。
- email 单独即可定位账号；带不存在的 email（即使 sub 正确）→ Invalid reset token，说明按 email 查库。

## 无副作用确认签名密钥
用同一 payload 造 `exp` 已过期的令牌：正确密钥 → "Reset token has expired"；错误密钥 / alg=none → "Invalid reset token"。据此外推 reset 端点与 access token 共用同一密钥。

## 利用链
1. 伪造 reset token → POST /reset-password {token,password} → 201 "Password reset successful"
2. POST /auth/login {email,password} → 201 {token, refreshToken, admin:{roles:[superadmin]}}（改密后 ver 递增，旧会话失效）
3. GET /admin/auth/me → 200 确认 superadmin；GET /admin/redeem/list、/admin/system-config 只读验证权限

## 前置
- 已知弱 JWT 密钥（可用 #690 的差分法先确认 access token 密钥）
- 一个存在的员工邮箱（forgot-password 的 201/404 oracle 可枚举）
- 不需要员工 UUID、不需要收邮件、不需要任何账号

## 失败排查
- 全部 "Invalid reset token"：type 字符串不对（先枚举连字符/下划线/驼峰变体），或签名密钥不是该值（用过期令牌做密钥差分）。
- 若正确密钥的过期令牌也回 "Invalid reset token"：说明用了独立 reset 密钥或先 decode 后查 DB，换思路。
- 注意账号级登录锁定（本目标第 4 次失败 403），改密后只做一次正确登录。