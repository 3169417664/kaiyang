# 后台 /workspace/api 的 POST 方法三态路由存在性 oracle（Origin 前置门）

## 0. 适用面与指纹

- 后台管理域 `admin.<主域>`，API 前缀 `/workspace/api/*`，后端为 Fastify。
- 错误信封固定：`{"error":{"code":"...","message":"...","request_id":"req-...","retryable":false}}`，响应带 `Server-Timing: app;dur=...`。
- 常见误判：只测 GET/HEAD 时被 CDN/静态层统一返回 SPA 404 → 误判“纯静态门面”。POST 方法可绕过静态层落到应用路由表，从而暴露 API 面。

## 1. 前置条件

- 零凭据（无 Cookie、无 Authorization）。
- `curl --http1.1`（HTTP/2 经代理会偶发 TLS EOF）；桌面 Chrome UA；body 用字面 `{}`；串行 ≥2s。
- 必须先跑同形随机路径阴性对照，否则 403 无法定性。

## 2. 步骤 1：目标路由

```bash
H='https://<ADMIN_HOST>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sS -k --http1.1 --noproxy '*' -A "$UA" -D - \
  -X POST "$H/workspace/api/auth/login" \
  -H 'Content-Type: application/json' -H 'Accept: application/json' \
  --data-binary '{}'
```

期望：

```http
HTTP/1.1 403 Forbidden
Content-Length: 107
Content-Type: application/json; charset=utf-8
Server-Timing: app;dur=0.6

{"error":{"code":"origin_denied","message":"请求来源无效","request_id":"req-jlma","retryable":false}}
```

判读：403 是**应用层**响应（有业务错误码、request_id、Server-Timing），不是 CDN/WAF 的统一拦截页。

## 3. 步骤 2：同形随机路径阴性对照（必做）

```bash
curl -sS -k --http1.1 --noproxy '*' -A "$UA" -D - \
  -X POST "$H/workspace/api/zzqNoSuchRoute9987/auth" \
  -H 'Content-Type: application/json' -H 'Accept: application/json' \
  --data-binary '{}'
```

期望：

```http
HTTP/1.1 404 Not Found
Content-Length: 0
```

无 `Content-Type`、无正文、无 `Server-Timing`。

对比结论：目标路由 `403 / 107B / JSON + request_id`，随机路径 `404 / 0B / 零正文`，字节级与结构级双重不同构 → 目标路由确实注册在 Fastify 路由表，403 不是全站兜底。

## 4. 步骤 3：未注册业务路径

```bash
curl -sS -k --http1.1 --noproxy '*' -A "$UA" \
  -o /dev/null -w '%{http_code} %{size_download}\n' \
  -X POST "$H/workspace/api/auth/mfa/verify" \
  -H 'Content-Type: application/json' --data-binary '{}'
# → 404 0B
```

说明 Origin 中间件只作用于已注册路由；未注册路由走空 404，进一步坐实 403 与 404 的语义分离。

## 5. 步骤 4：GET 维度与完整三态（同后端另一主机原始报文）

- `GET /workspace/api/auth/me`、`/wallets/overview`、`/orders`、`/accounts`、`/settings/registration`、`/finance/summary` → 全部 `401 / 102B`，body 含 `login_required`。
- `POST /workspace/api/rq7k2mz9x4v1p8/post`（随机）→ `404 / 106B`，Fastify 原生 `Route POST:... not found`。
- 业务写接口 `POST /workspace/api/payment-settings/check`、`/orders/<id>/cost/sync`、`/refunds/<id>/refresh`、`/products/<id>/preflight` → 全部 `403 / 107B`（同 `origin_denied`）。

## 6. 三态判据

| 响应形态 | 含义 |
|---|---|
| `403 / 107B` + `error.code=origin_denied` + `request_id` + `Server-Timing` | **路由已注册**，被 Origin/来源中间件挡在认证之前 |
| `401 / 102B` + `error.code=login_required` | **路由已注册**，登录门在位 |
| `404 / 0B`（无头无正文）或 `404 / 106B` Fastify `Route ... not found` | **路由未注册** |
| `200` + 业务数据 | 认证前直出，属鉴权缺失，需单独定级（本手册未观察到） |

关键：`403` 与 `404` 必须用同方法、同 headers、同 body 的同形随机路径做对照，否则无法排除“全站统一 403”。

## 7. 下一步（未验证，不得越级）

- 同 URL 同 body 追加 `Origin: https://<ADMIN_HOST>` 与同值 `Referer`：
  - 若 403 变为 `400/422/401` → 登录口接受任意来源，属独立问题，单独报。
  - 若仍 403 → 再试 `Origin: https://<主域>`、`Origin: null`，确认白名单粒度。
- 本条只交付「API 面存在 + 认证前存在 Origin 中间件」，**不是鉴权缺失，也未取得任何凭据**。

## 8. 失败原因

| 现象 | 原因 |
|---|---|
| 只测 GET/HEAD 得到 404 → 判“纯静态门面” | 静态层只兜底 GET/HEAD，必须补 POST 方法维度 |
| 403 无法定性 | 缺同形随机路径对照 |
| 请求直接 TLS EOF / 000 | HTTP/2 通道问题，加 `--http1.1`；或走了不兼容代理 |
| 随机路径也返回 401 | 该站是全站 catch-all 鉴权，需换 404 型负控或改用其他方法维度 |
| body 不是字面 `{}` | 可能落到不同解析分支，仅用于路由存在性时必须统一 body |
| 把 403 当“接口可未授权访问” | 403 是拒绝，恰好证明前置门在工作 |

## 9. 影响边界

- 坐实：后台 API 层真实存在、路由清单可按三态枚举、认证前存在 Origin 校验。
- 不坐实：任何管理接口可非预期调用、Origin 可绕过、存在弱口令或会话。
- 定级 info-expose / low。