# RBAC 阴性收口（不可利用，负面情报）

## 前置条件
- 任意注册账号即可拿 user JWT（注册无验证码；测试号 user_id=1137, role=user）
- 直连测试（清掉 http_proxy/https_proxy/all_proxy/HTTP_PROXY/HTTPS_PROXY 等环境变量，否则代理故障导致假 429/超时）
- 注意：login 共享 rate-limit 桶常被 429，直接注册新号绕过；新注册 token 数分钟内可能 401 INVALID_TOKEN，用 refresh_token 换新后恢复

## 请求与响应
1) exportData 三路径候选（GET+POST × export-data|exportData|export）：
   GET /api/v1/admin/accounts/export-data
   Authorization: Bearer <user JWT>
   → 403 {"code":"FORBIDDEN","message":"Admin access required"}（三路径同）
   POST 同路径（body: {"ids":[1],"includeProxies":true}）→ 404 page not found（gin 18B，路由仅 GET 注册）

2) OAuth 凭据交换端点 POST × 9（全 403 FORBIDDEN "Admin access required"）：
   - /api/v1/admin/gemini/oauth/exchange-code
   - /api/v1/admin/grok/oauth/exchange-code
   - /api/v1/admin/grok/oauth/sso-token
   - /api/v1/admin/grok/sso-to-oauth
   - /api/v1/admin/openai/refresh-token
   - /api/v1/admin/openai/create-from-codex-pat
   - /api/v1/admin/accounts/import/codex-session
   - /api/v1/admin/antigravity/oauth/exchange-code
   - /api/v1/admin/antigravity/oauth/refresh-token
   - /api/v1/admin/gemini/oauth/refresh-token → GET/POST/PUT 均 404（未挂载）

3) 无凭据直打（现场复核 2026-11-10）：
   GET /api/v1/admin/accounts/export-data（无 Authorization）→ 401 {"code":"UNAUTHORIZED","message":"Authorization required"}
   POST /api/v1/admin/grok/oauth/exchange-code（无 Authorization）→ 401 同上

## 判据与结论
命中判据：200 且 body 含 sk-/api_key/access_token 明文 → 唯一可能翻案条件，实测零命中。
三层墙：401 认证墙 → 403 RBAC 墙 → 404 未挂载。user 角色无任何路径触达上游凭据导出/交换。
对照：GET /api/v1/admin/channels 同样 403，确认进入 adminAuth 后被 RBAC 拦截。

## 失败/假阳性常见原因
- 代理环境变量未清导致连接失败被误判为服务端拦截
- 旧 token 失效（注册后短窗口 401 INVALID_TOKEN）误判为 RBAC——先 refresh 再测
- login 429 是共享桶限流，非封禁；注册新号即可

## 遗留线索（别在本面重复投入）
- key 余额由用户 balance 门控（key 级 quota 自设无法绕过用户余额门）
- admin 提升其它路径：重装面、渠道泄露面、支付伪造均已证否收口
- 值得另行验证：JWT 生命周期链路（fork token_version/会话校验翻新现象）