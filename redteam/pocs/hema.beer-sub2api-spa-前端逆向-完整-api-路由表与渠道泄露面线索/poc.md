# hema.beer (sub2api 自建 AI API 网关) SPA 前端逆向结果

## Bundle 结构
- 入口: /assets/index-CzyWm0Sr.js (主逻辑+API client, 192KB)
- locale: /assets/index-CJAeQp4d.js (en, 440KB), /assets/index-DPfJ5mys.js (zh, 421KB)
- vendor: vendor-vue-bL-Flfhp.js / vendor-i18n-D3KfkzNp.js / vendor-misc-MPGkE2QC.js
- 62 个懒加载 chunk（见 chunks.txt），含 ChannelsView-D9Two9dE.js（渠道管理视图，**尚未下载分析**——下一步渠道字段结构要从这里拿）
- axios 实例: baseURL = "/api/v1"（常量 ce="/api/v1"），Authorization: Bearer localStorage.auth_token
- UI 请求区分头: X-Admin-UI-Request / X-User-UI-Request

## 渠道/上游账号管理端点（admin 鉴权，共 300+ admin 路由）
- GET/POST /api/v1/admin/channels；PUT/DELETE /api/v1/admin/channels/{id}
- GET /api/v1/admin/channels/model-pricing | /admin/channels/monitor | /admin/channels/pricing | /admin/channels/pricing/sync-models
- 上游账号余额/配额探测（回显上游渠道余额的端点）：
  - GET /api/v1/admin/cn-providers/accounts/{id}/balance | /quota
  - GET /api/v1/admin/grok/accounts/{id}/quota；POST /admin/grok/accounts/{id}/reset-quota
  - GET /api/v1/admin/openai/accounts/{id}/quota/refresh；/referrals/invite|refresh；reset-quota
  - GET /api/v1/admin/accounts/{id}/upstream-billing-probe；POST /admin/accounts/upstream-billing-probe/batch
  - GET /api/v1/admin/accounts/{id}/ollama-cloud-usage | opencode-go-usage（+settings/refresh/session）
- OAuth 凭据交换端点（可能回显上游 token）：/admin/antigravity/oauth/exchange-code|auth-url|refresh-token；/admin/gemini/oauth/*；/admin/grok/oauth/sso-token|password|exchange-code；/admin/grok/sso-to-oauth；/admin/openai/refresh-token；/admin/openai/create-from-codex-pat；/admin/accounts/import/codex-session
- 渠道监控: /admin/channel-monitors*（run/history/duplicate）、/admin/channel-monitor-templates*
- 错误透传: /admin/error-passthrough-rules/{id}；公开配置 flag allow_user_view_error_requests=false（若开则普通用户可见上游错误→泄露上游 Authorization 风险面）

## 用户侧鉴权路由（axios 公开白名单函数 an() 反推）
/keys（用户 sk- key 管理，核心目标）、/keys/{id}、/user、/user/*、/groups/available、/groups/rates、/channels/available、/usage、/announcements、/redeem、/subscriptions、/channel-monitors、/payment/*（除 /payment/public、/payment/webhook 免鉴权）

## 免鉴权/安装面（重要嫌疑）
- GET /api/v1/setup/status、POST /api/v1/setup/install、/setup/test-db、/setup/test-redis（SetupWizardView-BHzf6Is7.js 引用；若安装已完成应拒绝，未实测）
- POST /api/v1/auth/login|register|login/2fa|forgot-password|reset-password|send-verify-code|validate-promo-code|validate-invitation-code
- GET /api/v1/settings/public、/api/v1/announcements、/api/v1/subscriptions/active|summary|progress
- WebSocket: /api/v1/admin/ops/ws/qps

## 配置事实（window.__APP_CONFIG__）
registration_enabled=true, promo_code_enabled=true, email_verify_enabled=false, payment_enabled=true, version=""（空，版本指纹需走 /admin/system/version）, 无任何 OAuth 开启, turnstile/captcha 全关

## 未发现
主 bundle/locale/vendor 中无硬编码密钥、无上游供应商 baseUrl/key 兜底值、无调试接口常量。渠道账号实体字段结构（key 字段名）在未下载的 ChannelsView/AccountsView chunk 中。