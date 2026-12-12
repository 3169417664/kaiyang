# Cloudflare Access 路径前缀缺口 → Chatwoot API 面直连（Chatwoot 4.17.0）

## 一句话结论
边缘零信任门禁（Cloudflare Access）只要把 `/api` 前缀放进 bypass/Allow，整个 Chatwoot 应用 API 面就从公网直达源站；应用自身的 401 是最后一道门，而版本号被匿名精确泄露。

## 前置条件
- 目标子域由 Cloudflare Access 保护：裸访问 302 到 `<team>.cloudflareaccess.com/cdn-cgi/access/login/<HOST>?kid=...`，响应头带 `www-authenticate: Cloudflare-Access resource_metadata=".../.well-known/cloudflare-access-protected-resource/"`。
- 应用为 Chatwoot（Rails + Caddy，`/api` 返回健康 JSON，`/app/login` 为控制台登录，`/public/api/v1/inboxes/...` 为 widget 面）。
- 执行机能直连（有系统代理必须 `--noproxy '*'`）。

## 复现（全部只读 GET，零凭据）

### 0. 基线：确认是 CF Access
```bash
curl -sk --noproxy '*' -o /dev/null -D - https://<HOST>/ | head -12
```
期望：
```
HTTP/2 302
location: https://<team>.cloudflareaccess.com/cdn-cgi/access/login/<HOST>?kid=<kid>&redirect_url=%2F
www-authenticate: Cloudflare-Access resource_metadata="https://<HOST>/.well-known/cloudflare-access-protected-resource/"
```
同一形态 302 的还有 `/favicon.ico`、`/robots.txt`、`/app/login`、`/graphql`、`/webhooks`、`/health`、`/up`、`/rails/info`、`/rails/info/properties`、`/assets/application.css`、`/packs`、`/sitemap.xml`、`/manifest.json`、`/.well-known/security.txt`、`/users/sign_in`、`/admin`、`/login`、`/tickets`、`/help`、`/help-center`、`/attachments`、`/exports` —— 即除 `/api` 外全覆盖。

### 1. 主判据：/api 直通源站 + 精确版本泄露
```bash
curl -sk --noproxy '*' -D - https://<HOST>/api
```
实测响应：
```
HTTP/2 200
content-type: application/json; charset=utf-8
content-length: 97
x-runtime: 0.016272
etag: W/"b12c61585a51625ff10246b102d9ead4"
via: 1.1 Caddy
referrer-policy: ...
strict-transport-security: ...

{"version":"4.17.0","timestamp":"2026-11-11 05:11:47","queue_services":"ok","data_services":"ok"}
```
`x-runtime` / `via: 1.1 Caddy` / 应用级 `etag` 是源站特征，区别于 Cloudflare 边缘页。带尾斜杠 `/api/` 同样 200。

### 2. 同前缀下的 agent API：匿名可达，仅剩应用鉴权
```bash
for p in /api/v1/accounts/1 /api/v1/accounts/1/conversations /api/v1/accounts/1/inboxes /api/v1/accounts/1/contacts; do
  printf '%s -> ' "$p"; curl -sk --noproxy '*' -o /tmp/b -w '%{http_code} %{size_download}\n' "https://<HOST>$p"
done
```
实测全部：
```
HTTP/2 401
content-type: application/json; charset=utf-8
x-runtime: 0.010552

{"errors":["You need to sign in or sign up before continuing."]}
```
64 字节、`x-runtime` 0.010–0.011s ⇒ 由 Chatwoot（Devise）生成，请求确实穿过 Access 到了源站。这类路由只需一个 `api_access_token`（agent profile 页生成）即可列出会话、收件箱、联系人。

### 3. 边界对照：放行规则精确锚定 `/api`，不是整站门禁失效
```bash
curl -sk --noproxy '*' -o /dev/null -D - https://<HOST>/public/api/v1/inboxes/abc/contacts/abc | head -6
# → HTTP/2 302  location: https://<team>.cloudflareaccess.com/cdn-cgi/access/login/...
```
`/public` 同类 widget API 仍被 Access 拦住 ⇒ 结论只能是「Access 的 path 里放行了 /api」，而不是「Access 没生效」。

### 4. 源站自绘 404（进一步证明回源）
```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' https://<HOST>/api/v1
# → 404 4492  （响应头 cf-apo-via: origin,host，Chatwoot "Page not found" 页）
```
`/api/v1/tickets`、`/api/v1/health` 同形。

### 5. 缺口不提供口令验证通道
```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' -X POST https://<HOST>/api/v1/auth/sign_in \
  -H 'Content-Type: application/json' -d '{}'
# → 404（Chatwoot 登录路由在 /app/login，不在 /api 前缀下）
```

## 判据汇总
| 观测 | 结论 |
|---|---|
| `/` 302 → `*.cloudflareaccess.com`，`/api` 200 JSON | 门禁存在但存在前缀缺口 |
| `/api` 响应含 `x-runtime` / `via: 1.1 Caddy` | 是源站直出，不是边缘页 |
| `/api/v1/accounts/1/*` 401 Devise JSON | 应用鉴权仍在，数据面需 token |
| `/public/api/...` 仍 302 | 缺口边界 = `/api` 前缀（精确匹配），非整站失效 |
| `/api/v1` 404 + `cf-apo-via: origin,host` | 回源确认 |

## 失败/误判的常见原因
1. **没加 `--noproxy '*'`**：出口代理按 SNI/Host 分流回 CF 边缘，看到的是 Access 登录页，误判「无缺口」。这是本类目标最高频的假阴性。
2. **只测 `/` 和 `/app/login`** 就断言 SSO 全覆盖。Access 是按 Application + path 配置的，必须逐前缀（`/api`、`/api/`、`/public/api`、`/graphql`、`/rails/*`）对照。
3. **浏览器带 Service Worker / 强缓存**，读到旧的 302。
4. **目标对 `/api` 另有 WAF 自定义规则**：此时需补浏览器 UA / Origin / Referer 才放行，先做 UA 差分再判定。
5. **302 目的地是源站自己**（如 `location: /app/login`）：那是应用路由跳转，不是 Access —— 看域名是不是 `*.cloudflareaccess.com`。
6. **边缘用 Workers/Tunnel 反代 `/api`**：语义不同，`/api` 200 可能是 worker 自己的响应，需看 `server`/`via` 头区分。

## 影响与延伸
- 被绕过的是**组织为内部客服台配置的零信任门禁**，不是 Chatwoot 自身认证：数据面仍 401。
- 真实风险在于纵深消失：一旦 `api_access_token` / agent 会话通过前端资源、浏览器历史、日志、`/public` widget 的 `website_token` 泄露，验证者**不需要过 SSO** 就能直连工单与客户 PII；同理，后续若出现 Chatwoot 未认证 API 缺陷（或该版本对应 CVE），门禁缺口直接变成数据面入口。
- 精确版本 `4.17.0` 被匿名泄露 → 可定向挑该版本已知漏洞，而不是盲扫。

## 拿 token 后的下一步（本次未取得，未读数据）
1. 从前端资源 / widget 引导脚本里找 `website_token`，从 `/app` 的登录后 profile 页或浏览器存储里找 `api_access_token`。
2. 带 `api_access_token: <token>` 直连 `https://<HOST>/api/v1/accounts/1/conversations`（绕过 Access，不需要 SSO cookie）。
3. `GET /api/v1/accounts/1/contacts` 取客户 PII；`/inboxes` 取渠道配置（可能含 SMTP/第三方 key）。