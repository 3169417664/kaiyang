## 判据（三者同时成立才可利用）
1. 登录成功响应 `Location: http://<host>`（或 `/api/auth/providers` 的 signinUrl 为 http、callback-url cookie 为 http%3A%2F%2F）。
2. `Set-Cookie: authjs.session-token=...; HttpOnly; SameSite=Lax` —— **无 Secure**、无 `__Host-` 前缀。
3. 目标域无 `Strict-Transport-Security`，且不在 Chrome HSTS preload：`https://hstspreload.org/api/v2/status?domain=<域>` 返回 status=unknown。

## 实测链路（cms.dexscreener.com）
- POST /api/auth/callback/credentials（form: csrfToken/email/password/callbackUrl）→ 302 Location: http://cms.dexscreener.com，Set-Cookie 无 Secure。
- 真实 Chromium 跟随 → GET http://cms.dexscreener.com/ 请求头携带完整 1758B session token；CF 边缘此后才 301 到 https（说明 token 先于加密到达边缘）。
- tcpdump 抓明文可见 `Cookie: authjs.session-token=...`。
- 截获 token 异地重放：GET /api/auth/session → 200，返回 user + firebaseToken；会话无 IP/UA 绑定。

## 坑与限制
- 无 on-path 位置时只能证明“泄露通道成立 + 令牌可复用”，不能声称已截获真实用户会话；报告需写清这一限制。
- Cloudflare Access 保护 UI 时，劫持 token 只能打 /api 与数据面，不能进 Access 后的可视化后台。
- 明文请求要真实发出才有效：用页面内 form.submit() 做顶层导航（fetch 会被 https→http 的混合内容/不安全重定向拦截）。
- HSTS preload 状态可能是缓存/延迟，务必同时实测响应头。