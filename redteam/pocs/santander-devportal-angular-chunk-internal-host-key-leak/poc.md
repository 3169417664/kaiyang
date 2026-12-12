# 开发者门户公开前端配置泄漏内网主机清单与门户 key

## 结论（本条能拿到什么）

对 `https://developer.santander.com.br/` 做纯匿名静态资源取证，得到两类东西：

1. **根页 `content-security-policy` 响应头**直白列出内部环境主机（预发/开发/生产三套）：
   - `gw.api.santanderbr.pre.corp`
   - `pob.eks.santanderbr.pre.corp`
   - `pob.eks.santanderbr.dev.corp`
   - `pob.eks.santanderbr.corp`
   - `esbapi.santanderbr.pre.corp`
2. **匿名可读的 Angular 按需 chunk**（`chunk-U6K6H4CJ.js` 1599B、`chunk-LRGAP5KZ.js` 901B）里的配置对象：
   - `redirect_pj_local` → `https://ibe.paas.santanderbr.pre.corp/auth/realms/PJ/...`（预发 Keycloak PJ realm）
   - `redirect_partner_local` → `https://gpe.paas.santanderbr.pre.corp/auth/realms/PJ/...`（合作伙伴身份端）
   - `redirect_pj_uri` → 正式环境 Keycloak 的 OIDC 授权 URL，带公开 `client_id`（前端设计上就是公开值，随构建轮换）
   - `apigeeAppkey`、`X-Application-Key`、`x-appname: POB`（门户自身公开 key，非机密）
   - `cross.api.santander.com.br` 下的门户后台接口清单：`user_registration_developer_portal/v1/users`、`maintenance_prospect_developer_portal/v1/prospects`、`publicly_accessible_content/v2/publicly_accessible_content`

性质：这是 **内网域名命名 + 身份端入口的侦察增量**，不是可直接利用的通道；key 为前端公开值。因此按 low / info-leak 记录，不夸大成凭据泄漏。

## 复现步骤

### 0) 前置

- `developer.santander.com.br` 公网可达，无需账号/Cookie/Token。
- 本机挂代理/代理池时：`curl --noproxy '*'`（Python `trust_env=False`），否则会拿到代理页造成假 200。
- 请求间隔 1~3s。

### 1) 根页 CSP 取内网主机

```bash
curl -sk --noproxy '*' -D - -o /dev/null -A 'Mozilla/5.0' \
  https://developer.santander.com.br/
# HTTP/2 200
# content-security-policy: default-src ... img-src ... https://gw.api.santanderbr.pre.corp
#   https://pob.eks.santanderbr.pre.corp https://pob.eks.santanderbr.dev.corp
#   https://pob.eks.santanderbr.corp ...; connect-src ... https://esbapi.santanderbr.pre.corp ...
```

判据：响应头出现 `*.pre.corp` / `*.dev.corp` / `*.corp` 的完整 `scheme://host`。

### 2) 首页取真实 chunk 名（不要猜 hash）

```bash
curl -sk --noproxy '*' -A 'Mozilla/5.0' https://developer.santander.com.br/ -o idx.html
grep -oE '(chunk|main)[-.][A-Za-z0-9]+\.js' idx.html | sort -u
```

### 3) 抓 chunk 并提取配置字段

```bash
for f in chunk-U6K6H4CJ.js chunk-LRGAP5KZ.js; do
  curl -sk --noproxy '*' -D "$f.hdr" -o "$f" \
    "https://developer.santander.com.br/$f"
  file "$f"; wc -c "$f"
  grep -oE '"(production|redirect_pj_uri|redirect_pj_local|redirect_partner_local|apigeeAppkey|systemCode|url_users|urlProspect|url_feature_flags)"[: ]*[^,}]*' "$f"
done
```

判据：
- 200 + `application/javascript`；
- 正文含 `redirect_pj_local` / `redirect_partner_local` 指向 `*.paas.santanderbr.pre.corp`；
- 含 `apigeeAppkey` / `X-Application-Key`；
- `chunk-LRGAP5KZ.js` 含 `https://cross.api.santander.com.br/...` 三条门户后台接口。

### 4) 结果怎么接下去用（本条之外，不含已验证成果）

- 内网主机名 → recon：检查公网 DNS 是否解析、Host 头/vhost 探测；后续若拿到内网落脚点，优先打 `ibe.` / `gpe.`（Keycloak PJ realm）与 `esbapi.` / `gw.api.`。
- Keycloak 主机 + `realm=PJ` + 公开 `client_id` → 只在公网可达的实例上读 `/auth/realms/PJ/.well-known/openid-configuration`，判断 DCR / token 端点。
- `cross.api` 接口清单 → 门户自身 key 的白名单测绘输入。

## 失败时的常见原因

1. **假 200**：没加 `--noproxy '*'`，拿到的是代理的错误页。
2. **猜 chunk 名**：Angular 每次发布 hash 都变，必须从首页 HTML / 主包现取。
3. **SPA fallback**：不存在的 chunk 也可能回 200 HTML → 必须先看 `content-type` 是否 `javascript`，再看字节数。
4. **CSP 只在部分路由下发**：多抓几个入口页（`/`、文档页、应用详情页）。
5. **只 grep 正文**：本条的 `pre.corp` 主机主要来自 **响应头**，不看 `-D -` 会漏。

## 边界

- 以上均为公开静态资源与响应头，未做认证绕过、未对内部主机发起请求。
- `apigeeAppkey`、`X-Application-Key`、`client_id` 为前端公开值（构建即轮换），不构成机密；如需复用请现场重取，不要照抄。
- 内部主机是否可达不属于本条结论，需另行验证。