# Sub2API v0.2.20 系 auth 域两枚 oracle 的封闭条件（负面情报，对照 KB#484/#487）

## 结论
0.2.20 系（含 v0.2.20a fork，HEAD 530c5e3）与 0.2.19 在 /api/v1/auth 域有两处结构性差异，使 KB#484/#487 的 oracle 在多数新部署上失效：

1. send-verify-code 账号存在性 oracle 的失效条件
   - handler（internal/handler/auth_handler.go SendVerifyCode）在 binding 之后第一动作即 VerifyCaptcha（turnstile/tencent/aliyun 三 provider 互斥）；
   - existsByEmailOrAlias→409 EMAIL_EXISTS 的 oracle 产生点在 service 层 SendVerifyCodeAsync 内部，位于 captcha 之后；
   - 部署开启 Turnstile（captcha provider config turnstileEnabled=true）时：任意邮箱（存在/不存在）一律 400 {"code":400,"message":"turnstile verification failed","reason":"TURNSTILE_VERIFICATION_FAILED"}，无区分度。
   - 注意：KB#484 实测实例是 0.2.19 且未开 captcha；0.2.20 系 + turnstile 开启的部署该 oracle 不成立，零黑盒判定方法=GET /api/v1/settings/public 看 turnstile_enabled 字段。

2. validate-promo-code 存在性+面额 oracle 的失效条件
   - handler（auth_handler.go:473）IsPromoCodeEnabled 检查先于 binding：功能关闭时空 code 或任意 code 均 200 {"code":0,"data":{"valid":false,"error_code":"PROMO_CODE_DISABLED"}}，DB 分支不可达，error_code 分级（NOT_FOUND/EXPIRED/MAX_USED/…）无从产生；
   - 功能开启时空 code 才会 400 "Invalid request: Key: 'ValidatePromoCodeRequest.Code'…"（=进 DB 分支信号，KB#487 判据仍适用）。
   - 该端点本身无 captcha（组层仅 BackendModeAuthGuard+auditLog），限流 10/min fail-close。

## 实测（api.laogou.org，Sub2API v0.2.20a fork，2026-11-13）
- POST /api/v1/auth/validate-promo-code {"code":""} → 200 PROMO_CODE_DISABLED；{"code":"XRETEST-7K2M9Q"} → 200 PROMO_CODE_DISABLED（复核）
- POST /api/v1/auth/send-verify-code 两个随机不存在邮箱 → 均 400 TURNSTILE_VERIFICATION_FAILED（复核）
- 共 4 发黑盒，限流未触发；send-verify-code 在 captcha 层被拦零发信副作用。

## 复用判据
对任何 Sub2API 部署先零请求看 /api/v1/settings/public：turnstile_enabled=true → 放弃 send-verify-code oracle；promo 功能关闭（黑盒空 code 一发即判）→ 放弃 promo oracle。两条件全命中则 /api/v1/auth 域公开 oracle 维度整体封闭，不再重试。