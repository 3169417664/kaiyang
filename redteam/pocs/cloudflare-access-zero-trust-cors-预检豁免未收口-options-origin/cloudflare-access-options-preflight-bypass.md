# Cloudflare Access CORS 预检豁免未收口 → 匿名直读源站

## 原理
Cloudflare Access 在边缘处理 CORS 预检（`OPTIONS` + `Origin` + `Access-Control-Request-Method`）走的是与业务方法不同的分支。若该 zone 的 Access 应用策略里预检豁免未收紧（常见于早期配置或「给前端跨域调试」时放过），预检请求会**跳过 Zero Trust 鉴权直接转发到源站**，源站正常应答。业务方法（GET/HEAD/POST）同时刻仍被 302 到登录页，因此形成「一眼 302，一 OPTIONS 就穿」的差分。

前提：
- 目标在某个 Cloudflare zone 内，且该主机套了 Cloudflare Access（裸 GET 302 → `<team>.cloudflareaccess.com/cdn-cgi/access/login/<host>?kid=...&redirect_url=...`）
- 三个头必须同时带：`Origin: <任意>`、`Access-Control-Request-Method: <任意合法方法>`；方法必须是 OPTIONS
- 豁免是 **per-host** 配置，同 zone 不同子域结论可完全不同（实测同域 10+ 台里只有 1 台还漏）

## 最小判定集（4/4 通过才算成立）

### 1) 基线：确认确实套 Access（否则本条无意义）
```
GET / HTTP/2
Host: argo-prod.infini-labs.xyz
Origin: https://x.example
User-Agent: Mozilla/5.0
```
→ `HTTP/2 302`，`location: https://infini-labs.cloudflareaccess.com/cdn-cgi/access/login/argo-prod.infini-labs.xyz?kid=...&redirect_url=%2F`

### 2) 命中：预检穿透（源站自有响应头 + 应用层 body）
```
OPTIONS / HTTP/2
Host: argo-prod.infini-labs.xyz
Origin: https://x.example
Access-Control-Request-Method: GET
User-Agent: Mozilla/5.0
```
→
```
HTTP/2 200
content-type: text/html; charset=utf-8
content-security-policy: frame-ancestors 'self';
x-frame-options: sameorigin
x-xss-protection: 1; mode=block
strict-transport-security: ...
content-length: 1902
<body><title>Argo CD</title>…
```
判据是**源站头在**（`frame-ancestors 'self'`、`x-xss-protection` 都是 Argo CD server 自吐的），不是裸 200。

### 3) 证明确实到应用层而非边缘兜底（关键防误报）
```
OPTIONS /healthz          → 200, text/plain, "ok"
OPTIONS /swagger.json     → 200, application/json, 345399B, {"swagger":"2.0",… 79 条 /api/v1/* …}
OPTIONS /nonexistent-zz9k2 → 200/404, 43B, "404 page not found"（Go 默认 404 = 源站路由层）
OPTIONS /main.<hash>.js    → 200, 2424911B（React 16.14.0 SPA bundle）
```

### 4) 同 zone 差分（证明不是整域通病，定位可利用主机）
同类主机逐台跑第 1/2 步，结果必须分三类记录：
| 结果 | 含义 |
|---|---|
| 200 + 源站头 + 应用层 body | 预检豁免生效，**可用** |
| 403 + ~1265B HTML `Attention Required` / `Just a moment` | Access 已收紧，challenge |
| 405 或 204 + `content-length: 0`，无源站头 | CF 边缘自己应答，源站未被触达（`204` 型对任意路径同形，纯噪声） |

实测分布（argo 系 zone）：仅 `argo-prod` 为第一类；`grafana-prod/-dev`、`qa-platform`、`scalar`、`argo-dev`、`argo-staging`、`bytebase`、`mb-dashboard`、`nacos-prod` → 403 challenge；`admin-dev/-admin-sandbox/crm` → 405；`api-crm/-api-dev-crm` → 204。所有主机去掉 `Origin`+`ACRM` 的裸 OPTIONS 一律 400（Access 预检层）。

## 利用上限
预检拿到的是**源站匿名面**，不是登录态：
- Argo CD：SPA、/healthz、/swagger.json、静态 bundle 可读；`/api/v1/applications` 等仍需 token（除非另有匿名策略）
- 收益定位=版本/API 契约测绘 + 前端 bundle 逆向，据此打已知 CVE、找默认口令、拿 `resource/actions/v2` 类动作面
- swagger 里的 79 条路径可逐条 OPTIONS 确认存在性（用第 3 步的 404 对照去噪）

## 失败原因对照（逐个排除）
- `400` 空体 → 只发了 OPTIONS，缺 `Origin` 或 `Access-Control-Request-Method`
- `403` 大页 → 该主机已收紧
- `405`/`204` 且无源站头 → 边缘应答，源站没碰到
- 任意路径恒 200 且字节一致 → SPA catch-all，需靠 `/healthz`、`/swagger.json`、源站 404 三条区分
- 换主机失效 → 豁免 per-host，不能推广

## 后续路径
`/api/v1/*` 全清点 + bundle 逆向后：按版本比对 Argo CD 已知 CVE（此处按 React 16.14.0、source hydrator、globalProjects、OCI tags、`resource/actions/v2` 推定 2.9/2.10 代，未钉死）；或走 UI 默认口令 / IdP 配置缺陷。
