# mcpproxy(:38003) /admin 控制台 SPA 匿名可读 → 80+ 条管理接口蓝图与 Cursor 账号池凭据面测绘

## 0. 结论与适用面

端口首页自称 `mcpproxy`，但 `/metrics` 指标族全部以 `cursorbugproxy_` 开头：真实身份是 **cursorbugproxy**（Cursor 账号池轮询反代 + 下游 OpenAI/Anthropic 兼容网关），**不是 MCP 协议代理**。

可达面分三层：
- `/mcp`、`/sse`、`/tools`、`/api/v1/tools` 等 12 条 MCP 语义路径：全部 Express 原生 404（路由未挂载，无鉴权层参与）⇒ 无匿名工具面，不要发 JSON-RPC `tools/list`。
- `/admin`：管理控制台单体 SPA 匿名 200 可读（约 335KB，内联 CSS + 全部业务 JS），明文列出 `const AB='/admin'`、`fetch(AB+'/api'+path)`、登录协议与 **80+ 条 `/admin/api/**` 路径常量**。
- 数据层：`/admin/api/overview` → 401、`/v1/models` → 401，逐路由鉴权正确，未取得任何后台数据。

价值定位：`info-expose / 管理面测绘`。泄露的是管理前端包与接口蓝图（SPA 静态资源的固有形态），不是数据泄露；但它把「单口令 + TOTP 管理员登录面」和账号池 token/凭据端点全部点名，是后续弱口令、会话复用、凭据提取的直接靶图。

## 1. 前置条件

1. 目标 HTTP 明文高位端口可达；零账号、零 Cookie、零 Authorization。
2. `curl 8.x` 直连，必须 `--noproxy '*'`（走 mitm 代理常见 403/502/000 或 body 被改写）。
3. 串行 ≥1s，全部只读 GET；不要对 `/admin/api/**` 做写操作。

## 2. 复现步骤与判据

### 2.1 端口身份（必做，先推翻「MCP 代理」假设）

```bash
H=http://<target>:<port>
curl -sS --noproxy '*' -D - "$H/metrics"
```

命中：`200 / text/plain; version=0.0.4`，指标族全部 `cursorbugproxy_*`：

```
cursorbugproxy_uptime_seconds 33614
cursorbugproxy_usage_requests_total 21120
cursorbugproxy_usage_tokens_total{kind="prompt_total"} 890195733
cursorbugproxy_accounts{bucket="total"} 0
```

判据：前缀不是 `cursorbugproxy_*` ⇒ 端口身份判定需重来（可能只是同名前端壳）。
补充身份证据：`GET /` → 200，title「mcpproxy」，文案「服务运行中 · 下游 API 正常对外提供 · 管理请访问后台控制台」；`GET /health` → 200 `{"ok":true,"redis":true,"mysql":true}`（匿名自曝 MySQL/Redis 在线，可作数据库面派发线索）。

### 2.2 MCP 面阴性矩阵（防止把 404 误判成鉴权拦截）

```bash
for p in /mcp /sse /tools /api/tools /api/v1/tools /api/servers /api/v1/servers \
         /api/config /api/status /api/v1/status /openapi.json /docs; do
  printf '%-18s ' "$p"
  curl -sS --noproxy '*' -o /tmp/b -w '%{http_code} %{size_download}\n' "$H$p"
  head -c 120 /tmp/b; echo
done
```

命中：全部 `404` + Express 原生 HTML `<pre>Cannot GET <path></pre>`，长度与路径名一一对应；无统一 401/403 外壳、无 `Allow` 头 ⇒ 路由未挂载。
判据：任一 MCP 路径返回 200 或可建立 SSE 流 ⇒ 本结论形态不同，需重新评估工具面。

### 2.3 管理面（决定性差分）

```bash
curl -sS --noproxy '*' -D admin.hdr -o admin.html "$H/admin"
curl -sS --noproxy '*' "$H/admin/api/me"
curl -sS --noproxy '*' "$H/admin/api/overview"
```

命中：
- `GET /admin` → `200 / 335135B / text/html`，`<title>mcpproxy 控制台</title>`；
- `GET /admin/api/me` → `200 / 37B` `{"authed":false,"totpRequired":false}`（匿名可读登录态探针，自证后台支持 TOTP 二次验证）；
- `GET /admin/api/overview` → `401 / 24B` `{"error":"unauthorized"}`（数据层鉴权正确）。

判据：`/admin` 200 且体积 ≈335KB、内联 JS 出现 `/admin/api` 字面量 ⇒ 管理前端未收口；`/admin/api/overview` 若返回 200 业务 JSON ⇒ 升级为后台数据未授权，需重新定级。

### 2.4 从 SPA 静态提取接口蓝图（不调用任何一条）

```bash
grep -oE "[\"']/admin/api[^\"']*[\"']" admin.html | sort -u
grep -nE "const AB=|/api/login|totp|needTotp" admin.html | head -30
```

命中要点：
- 入口约定：`const AB='/admin'; async function api(path,opts){const r=await fetch(AB+'/api'+path,...)}`；401 且 `path!=='/login'` 时强制回登录页。
- 登录协议：`POST /admin/api/login`，body `{"user":"<input id=li-user>","pass":"<input id=li-pass>","totp":"<input id=li-totp>"}`；失败回 `j.error`，`j.needTotp` 为真时显形 TOTP 输入行。
- 80+ 条管理路径，最高价值的 8 条：`/cursor-keys/session-tokens`、`/credentials`、`/wire-tokens`、`/downstream-keys`、`/totp`、`/totp/begin|confirm|disable`、`/proxies`、`/worker/key`（另含 `/accounts`、`/cursor-keys/*` 全族、`/models/*`、`/logs/export`、`/usage-daily` 等）。
- 前端 13 个 TAB：overview / accountlist / groups / proxies / accounts / models / dkeys / usage / chat / events / conversations / logs / settings。

### 2.5 下游网关边界（对照，证明不是全站裸奔）

```bash
curl -sS --noproxy '*' "$H/v1/models"
curl -sS --noproxy '*' "$H/v1"
```

命中：`401 / 86B` `{"type":"error","error":{"type":"authentication_error","message":"缺少 API Key。"}}` ⇒ 下游反代面需要独立的 API Key，与 `/admin` 是两套鉴权。

## 3. 判读速查

| 现象 | 结论 |
|---|---|
| `/metrics` 前缀 `cursorbugproxy_*` | 端口确为 cursorbugproxy，不是 MCP 代理 |
| `/mcp` 等 12 条全 404 + Express 原生页 | 路由未挂载，MCP 方向封口，不要发 JSON-RPC |
| `/admin` 200 / ~335KB / 含 `/admin/api` 常量 | 管理控制台 SPA 与接口蓝图匿名泄露 |
| `/admin/api/me` 200 JSON 布尔 | 匿名登录态探针，可判 TOTP 是否开启 |
| `/admin/api/overview` 401 `{"error":"unauthorized"}` | 数据层鉴权正确，止步于 info-expose |
| `/admin/api/overview` 200 业务 JSON | 形态升级为未授权访问后台数据，需重新定级 |

## 4. 失败时的常见原因

1. **走了本机/平台代理**：必须 `--noproxy '*'`；否则可能是代理返回的 403/502/000 或统一错误页。
2. **只测 `/mcp` 就下结论**：该端口不是 MCP 代理，真实管理面在 `/admin`；漏测 `/admin` 会误报「无管理面」。
3. **把 Express 404 当成鉴权拦截**：看响应体是否是 `Cannot GET <path>` 且无统一 JSON 错误外壳；是则路由未挂载，不是 401。
4. **`/admin` 返回 401/404**：可能改版或换了挂载前缀；从首页文案「管理请访问后台控制台」和静态资源路径反推。
5. **SPA 体积对不上**：CDN/压缩会改变 bytes，判据以 `title` + `/admin/api` 常量 + `/admin/api/me` JSON 三者同时成立为准。
6. **对 `/admin/api/**` 直接发写请求**：会造成状态变更且打草惊蛇；本条只做静态提取与只读探针。

## 5. 后续利用方向（未在本条验证）

- 用提取出的 `/admin/api/login` 做单因子口令在线验证（需额外确认限速/锁定/验证码；`/admin/api/me` 显示 `totpRequired:false` 仅为当前匿名态，不代表管理员未开 TOTP）。
- 若后续取得管理员会话，优先看 `/cursor-keys/session-tokens`、`/credentials`、`/wire-tokens`、`/downstream-keys`、`/worker/key` 五类凭据出口。
- `/health` 自曝 MySQL/Redis 在线，可作为同宿主数据库面（6379/3306/管理面板）的派发线索，但不要据此宣称数据库可访问。