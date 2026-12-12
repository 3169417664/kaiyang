# Sub2API v0.2.20 匿名路由面全集（源码基准 + 黑盒基线）

## 源码取法
`git clone --depth 1 https://github.com/Wei-Shaw/sub2api.git && git fetch --depth 1 origin tag v0.2.20 && git checkout v0.2.20`（tag → dab829a）。
入口：`backend/internal/server/router.go:registerRoutes` → `routes/{common,auth,user,model_plaza,admin,mcp,gateway,payment}.go` + `handler/page_handler.go:RegisterPageRoutes` + `internal/web/embed_on.go:shouldBypassEmbeddedFrontend`。

## 无 jwtAuth/adminAuth/apiKeyAuth 的注册点（全量）
1. GET /health → 200 {"status":"ok"}（15B）
2. POST /api/event_logging/batch → 200 空
3. GET /setup/status → 200 {"code":0,"data":{"needs_setup":false,"step":"completed"}}（58B，固定值）
4. GET /.well-known/oauth-protected-resource
5. GET /.well-known/oauth-protected-resource/api/v1/mcp
6. GET /.well-known/oauth-authorization-server
   → 4-6 在 MCP_PUBLIC_URL 未配置时统一 503 {"error":"server_error","error_description":"MCP is disabled; set MCP_PUBLIC_URL to enable it"}（95B）；此时匿名 POST /api/v1/mcp/oauth/{register,token,revoke} 亦不可用
7. /api/v1/auth 组（仅 BackendModeAuthGuard+auditLog）18 条 GET：{linuxdo,github,google,wechat,oidc,dingtalk}/start、/{github,google,linuxdo,wechat,oidc,dingtalk}/callback、linuxdo|oidc|dingtalk|wechat /bind/start、wechat/payment/start|callback
   实测：未配置的 provider 一律 404 {"code":404,"message":"oauth login is disabled","reason":"OAUTH_DISABLED"}（74B，wechat 75B、dingtalk callback 83B）；dingtalk/wechat-payment 的 start/callback 走 302 到前端 /auth/...#error=...（无 client_id/redirect_uri 回显）
8. GET /api/v1/settings/public → 200（站点开关 JSON，含 version/turnstile_site_key/channel_monitor_* 展示开关，无渠道/账号/额度/用量数据）
9. GET /api/v1/settings/email-unsubscribe → 无 token 时 400 {"code":400,"message":"token is required"}（42B）；带 token 会写退订状态
10. GET /api/v1/model-plaza（optionalJWT+BackendModeUserGuard）→ 关闭时 404 {"code":404,"message":"Model plaza is not enabled"}（51B）
11. GET /api/v1/plugin-ui/:token/*path（admin.go 顶部、无 adminAuth）→ token 无效 410/0B；缺路径 404/18B
12. GET /api/v1/pages/:slug/images/*filename（无 JWT，handler 内 slug 正则+visibility+resolvePageImagePath 限定目录）→ 不存在时 404/0B
13. POST /api/v1/payment/public/orders/verify（匿名，20/min）、POST /orders/resolve（resume token）
14. GET /api/v1/payment/webhook/easypay（匿名 GET，会改订单状态）+ POST webhook {alipay,wxpay,stripe,airwallex}
15. SPA fallback：所有非 bypass 前缀路径返回 index.html 200（常见 3595B），/monitor、/monitors、/channel-monitor、/status 都是它——不是数据页
bypass 前缀：/api/、/v1/、/v1beta/、/backend-api/、/antigravity/、/setup/、/health、/models、/responses、/chat/completions、/embeddings、/messages/count_tokens、/alpha/search、/web_search、/x_search、/tts、/stt、/realtime、/custom-voices、/contents/generations/tasks、/v3/contents/generations/tasks、3 条 /.well-known/*

## 网关/管理面
/v1/*、/v1beta/*、/backend-api/codex/*、/antigravity/*、四个前缀的 /contents/generations/tasks（seedance）全部 apiKeyAuth；/v1/sub2api/billing 401/143B API_KEY_REQUIRED。无 /v1/files、/v1/balance 注册。
/api/v1/admin/* 全部 adminAuth（401/58B {"code":"UNAUTHORIZED","message":"Authorization required"}）。

## 判据基线（测任何 Sub2API 部署先跑这 6 个）
| 请求 | 期望 | 含义 |
|---|---|---|
| GET /health | 200/15B | 阳性对照 |
| GET /api/v1/settings/public | 200/约2-4KB | 版本/开关面（turnstile_enabled、mcp_enabled、model_plaza_enabled、channel_monitor_*） |
| GET /api/v1/channel-monitors | 401/68B | 用户组路由存在 |
| GET /api/v1/admin/channel-monitors | 401/58B | admin 组存在 |
| GET /api/v1/nonexistent-xyz | 404/18B | gin 未注册基线 |
| GET /monitor | 200/3595B HTML | SPA fallback，非数据 |

## 负面结论
public 监控面不存在：channel_monitor_enabled=true/mode=custom 只影响登录后 dashboard 展示；上游无匿名 monitor 路由。除非 fork 新增私有匿名路由（本部署 mode=custom 证明 fork 改过 normalize 逻辑），否则匿名面无数据泄露。

## 本意图外线索
- /api/v1/payment/public/orders/verify 匿名 POST（20/min）与 /orders/resolve 值得单独作为订单枚举方向。
- GET /api/v1/payment/webhook/easypay 匿名 GET 会写订单状态，噪声大。