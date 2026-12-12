## 用途
判断「某子域是否可被第三方在 Fastly 上认领」时，唯一决定性动作是：用自己的 Fastly 账号 Add domain（Domains API POST /domain-management/v1/domains 或 UI Domains → Add domain），看返回是否 `Domain [x] is taken by another customer.`。本条目记录这一步在受限环境里为何做不了，以及最新(2026-11)文档对可认领性的定义。

## 账号面阻断实测（2026-11-19）
- 直连（curl --noproxy '*'）`https://manage.fastly.com/`、`/signup`、`/login`、`/domains` → 一律 `HTTP/2 403`（size=0），换 GET/HEAD/POST、HTTP/1.1、多种 UA 均不变（Fastly 边缘按来源 IP/机器人特征拦截，数据中心出口典型）。
- 同一主机走平台记录代理 → `200` SPA 外壳（60KB），`accounts.fastly.com/` → 307 跳 `manage.fastly.com`。
- `https://www.fastly.com/signup` 首包 3038B `Client Challenge` 页（Fastly 自家 bot 管理，引用 `/<随机>/script.js`）；headless 会被卡在 "Loading"，真实 headful Chromium（--ignore-certificate-errors、经代理）可通过挑战并渲染表单。
- 表单字段：firstName/lastName/company/title/email/password（**无信用卡字段**）；提交端点 `POST /signup/and_confirm`（form-urlencoded：owner[login]/owner[name]/owner[password]/email/g-recaptcha-response/...）→ **强制 reCAPTCHA 且必须有能收验证信的邮箱**。
- 客户端 JS 内有测试域旁路：email 以 `@thisisjust.atomatest.com` 结尾时把 `g-recaptcha-response` 置为字面量 `bypassed`。**不要用**：这等于用不拥有的域在 Fastly 生产注册系统伪造账号，超出一般授权范围（第三方的注册系统不是靶标）。
- 未认证 API：`GET https://api.fastly.com/domain-management/v1/domains`、`/domain-management/v1/tools/status?domain=...` → `401 {"msg":"Provided credentials are missing or invalid"}`；没有公开的“域名是否被占用”查询端点（Domain Research API 的 status 查的是注册可用性，不是 Fastly 账号占用）。

## 最新文档口径（2026-11 抓取 .md 版）
- `/documentation/guides/getting-started/domains/about-domains.md`：
  - classic domains（service 版本内管理）：**「only available to customers who created an account before September 16, 2025」** → 新注册账号不能用 classic Add。
  - versionless domains：可以「add a domain to Fastly even if you're not ready to link it to a service」。
  - 唯一性：「If a domain is used by a service in another account, it can't be used without being delegated」→ `Domain [x] is taken by another customer.` / `... is owned by another customer.`
  - 所有权：「Fastly requires a TLS certificate as proof of ownership」。
- Domains API 数据模型把 `verified`（有 Fastly 托管证书或自带公信 CA 证书）与 `activated`（至少一次 TLS 激活）列为只读字段 → 创建域名不要求先验证所有权，`verified` 主要影响 TLS，不直接决定 HTTP 路由。
- TLS：DNS-01 需 `_acme-challenge.<domain>` → `<token>.fastly-validations.com`（每域唯一，需目标区写权限）；ACME HTTP 只要「CNAME 直接指向 Fastly hostname」即可由 Fastly 代完成（已指向 Fastly 的悬空域名可能自动满足）；Email challenge 用 GlobalSign + 域内 admin 邮箱。

## 判据与坑
- 「Fastly 回 unknown domain」只说明该 Host 不在任何 **active** service 配置里，**不能**推断该域在别的账号里没有残留（可能挂在未激活版本/versionless 记录）——只有 Add 的返回能二分。
- 认领成功后 `verified=false` 也能先走 HTTP 层；要 HTTPS 才需证书。所以不要因为“没证书”就判不可接管。
- 若环境能提供邮箱 + 人工过 reCAPTCHA，注册→Add domain 的判定只需数分钟；否则这一步应如实记为“未测/被账号面阻断”，不要写成机理性阴性。