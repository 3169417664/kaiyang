# Amazonq2api(:8009) OpenAPI/Swagger/ReDoc 匿名公开 → 账号池凭据 schema 与单口令管理员登录面测绘

## 0. 结论与适用面

目标 `:8009` 为 **Amazonq2api**（FastAPI/uvicorn，`server: uvicorn`，版本 0.1.0；OpenAI 兼容网关 + Amazon Q 账号池管理）。文档层与前端控制台完全匿名可达：

- `GET /openapi.json` → 200 / 14806B，`openapi: 3.1.0`，`info.title = "v2 OpenAI-compatible Server (Amazon Q Backend)"`，`version = 0.1.0`，`components.securitySchemes = {}`，全局 `security = null`，`paths = 14`，`schemas = 13`。
- `GET /docs` → 200 / 970B（Swagger UI）、`GET /redoc` → 200 / 930B、`GET /` → 200 / 30173B（title「Amazonq2api 前端控制台 · 账号管理 + Chat 测试」）。
- 数据面鉴权在位：`GET /v2/accounts` 匿名 401 / 64B `{"detail":{"error":"access control validation","code":"UNAUTHORIZED"}}`；带任意 `Authorization: Bearer <随机串>` 翻为 401 / 65B `{"detail":{"error":"Invalid password","code":"INVALID_PASSWORD"}}` ⇒ 服务端把 Authorization 头直接当管理员口令比对，构成两态可区分的单因子口令校验面（与前端 `getAuthHeaders() → {'Authorization': 'Bearer ' + localStorage.adminPassword}` 实现吻合）。
- 未取得任何账号/token/上游凭据数据，不构成鉴权绕过。定级 low：标准 FastAPI 文档面暴露 + 凭据字段名级信息，价值是完整的「单口令管理员 + Amazon Q 账号池凭据容器」暴露面地图与两态口令校验判据。

## 1. 前置条件

1. 目标 HTTP 明文高位端口可达（本例 :8009）。
2. 零账号、零 Cookie、零 Authorization。
3. `curl --noproxy '*'` 直连（本类高位端口走平台 mitm 常被改写或 TLS EOF）；串行 ≥2s，全程只读。

## 2. 复现步骤与判据

### 2.1 主判据：OpenAPI 匿名可取且无安全声明

```bash
H=http://<target>:8009
curl -sS --noproxy '*' -D hdr.txt -o openapi.json -w '%{http_code} %{content_type} %{size_download}\n' "$H/openapi.json"
python3 - <<'PY'
import json
d=json.load(open('openapi.json'))
print(d['openapi'], d['info']['title'], d['info']['version'])
print('securitySchemes =', d.get('components',{}).get('securitySchemes'))
print('global security =', d.get('security'))
print('paths =', len(d['paths']), 'schemas =', len(d['components']['schemas']))
for p in d['paths']: print(p, list(d['paths'][p].keys()))
print('cred fields =', [k for k in d['components']['schemas'].get('AccountCreate',{}).get('properties',{}) if k in ('clientId','clientSecret','refreshToken','accessToken')])
PY
```

命中：
- `200 / application/json / 14806B`；
- `securitySchemes = {}` 且 `security = None`；
- `paths = 14`、`schemas = 13`；
- `components.schemas.AccountCreate.required` 含 `clientId`、`clientSecret`，属性含 `refreshToken`、`accessToken`（`AccountUpdate`、`BatchAccountCreate` 同族）。

14 条路径全清单（按用途分组）：
- 管理员认证：`POST /api/login`（请求体仅 `password` 单字段）
- 账号池：`GET|POST /v2/accounts`、`POST /v2/accounts/feed`（批量导入）、`GET|PATCH|DELETE /v2/accounts/{account_id}`、`POST /v2/accounts/{account_id}/refresh`
- OAuth：`/v2/auth/start`、`/v2/auth/claim`、`/v2/auth/status/{...}`
- 模型/兼容面：`/v1/messages`、`/v1/chat/completions`、`/v1/models` 等

判据：`securitySchemes` 为空 + 14 条 path 全部可读 ⇒ 文档面未收口。若 `/openapi.json` 404/401，则形态不同（可能关闭了 docs 或换了前缀），改用 `/docs`、`/redoc` 与前端 `/` 判断。

### 2.2 数据面边界（防止把信息泄露误报成未授权）

```bash
curl -sS --noproxy '*' -w '\n%{http_code} %{size_download}\n' "$H/v2/accounts"
curl -sS --noproxy '*' -H 'Authorization: Bearer zz_fake_probe' -w '\n%{http_code} %{size_download}\n' "$H/v2/accounts"
```

命中两态：
- 无 Authorization：`401 / 64B` `{"detail":{"error":"access control validation","code":"UNAUTHORIZED"}}`
- 任意非空 Bearer：`401 / 65B` `{"detail":{"error":"Invalid password","code":"INVALID_PASSWORD"}}`

判据：两态可区分 ⇒ 服务端把该头当管理员口令比对（非标准 Bearer token 校验）。这是后续单口令在线验证的判据，但本条未做口令爆破、未取得任何账号数据。

### 2.3 文档与前端控制台三连

```bash
for p in /docs /redoc /; do curl -sS --noproxy '*' -o /tmp/x -w "$p %{http_code} %{size_download}\n" "$H$p"; done
curl -sS --noproxy '*' "$H/" | grep -E "getAuthHeaders|adminPassword|Authorization" | head
```

命中：`/docs` 200/970B（Swagger UI 标题同 OpenAI-compatible Server）、`/redoc` 200/930B、`/` 200/30173B（前端控制台）。前端内联 JS：`getAuthHeaders()` → `{'Authorization': 'Bearer ' + localStorage.getItem('adminPassword')}`；`authFetch` 401 即清 localStorage 并跳 `/login`。

### 2.4 阴性对照（证明不是全站放行）

```bash
curl -sS --noproxy '*' -o /dev/null -w '/api/accounts %{http_code} %{size_download}\n' "$H/api/accounts"          # 404/22B {"detail":"Not Found"}
curl -sS --noproxy '*' -o /dev/null -w '/v1/chat/completions %{http_code} %{size_download}\n' "$H/v1/chat/completions"  # 405/31B + Allow: POST
```

判据：未注册前缀 404、错方法 405 + `Allow` ⇒ 路由级鉴权与 FastAPI 正常行为，排除通配伪装。

## 3. 判读速查

| 现象 | 结论 |
|---|---|
| `/openapi.json` 200 + `securitySchemes={}` + `security=null` | 文档面匿名暴露成立 |
| `paths=14` 且含 `/v2/accounts`、`/v2/auth/*`、`POST /api/login` | 账号池管理面全清单泄露 |
| `AccountCreate` 含 clientId/clientSecret/refreshToken/accessToken | Amazon Q 上游凭据容器 schema 泄露 |
| `/v2/accounts` 无头 401/64B vs 任意 Bearer 401/65B | 服务端把 Authorization 当管理员口令，单因子口令校验面 |
| `/v2/accounts` 200 返回账号 JSON | 升级为未授权读取账号池，需立即重新定级 |

## 4. 失败时的常见原因

1. **走代理**：`--noproxy '*'` 必加；否则常见 000/TLS EOF 或 body 被改写，全阴性假结论。
2. **端口写错/服务换端口**：先 `GET /` 看 title 是否为「Amazonq2api 前端控制台」；不是则不是同一产品。
3. **`/openapi.json` 被关闭**：试 `/docs`、`/redoc`、`/api/openapi.json`；部分 FastAPI 部署把 docs_url 改到 `/api/docs`。
4. **把 401 当「没有漏洞」**：本条只主张文档层与字段名级泄露；数据面 401 是边界，不是否定项。
5. **只测 `/api/accounts` 就判无管理面**：真实前缀是 `/v2/accounts`，`/api` 前缀未注册（404）。
6. **带空 Authorization 头**：空值不一定触发 `INVALID_PASSWORD` 分支；用非空随机串做两态判定。

## 5. 后续利用方向（未在本条验证）

- `POST /api/login` 仅 `password` 单字段、无用户名：若无限速/无锁定/无验证码，构成可直接在线验证的单因子口令面（本条未爆破）。
- 若取得管理员口令，优先读取 `/v2/accounts`（账号池）、`POST /v2/accounts/feed`（批量导入，注意写操作）与 `/v2/auth/*`（OAuth 凭据流）。
- 同宿主其他高位端口常为同运营方的账号池/卡池控制台，可用「/openapi.json + securitySchemes 为空 + 凭据字段名」作为统一指纹批量测绘。