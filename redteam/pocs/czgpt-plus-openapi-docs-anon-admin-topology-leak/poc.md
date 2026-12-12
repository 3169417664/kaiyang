# czgpt.plus 零鉴权 OpenAPI/Swagger 全量后台接口拓扑泄露

## 0. 目标与指纹

| 项 | 值 |
|---|---|
| 站点 | https://czgpt.plus |
| 源站 | 23.94.111.62:443（Server: openresty，非 Cloudflare） |
| 产品 | info.title = `KM 兑换凭证系统`，info.version = `8.20.1`，openapi = `3.1.0` |
| 技术形态 | FastAPI/Starlette 风格，`/openapi.json` + `/docs` 同时在线 |
| 实测规模 | paths=199 / operations=227 / components.schemas=192 / `/admin/` 路径 180 条 |

## 1. 前置条件

- 零账号、零 Cookie、零 Token、零 Referer
- 能直连源站：本机或平台有 HTTP 代理时必须 `--noproxy '*'`，否则响应会被改写或 TLS 中断（本类目标最常见的假阴性来源）
- 全程只读 GET，不写任何数据、不试任何口令

## 2. 四发定论（顺序不能省）

### 2.1 规范本体零鉴权

```http
GET /openapi.json HTTP/1.1
Host: czgpt.plus
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Accept: */*
```

```http
HTTP/1.1 200 OK
Content-Type: application/json
Server: openresty
Content-Length: 344929

{"openapi":"3.1.0","info":{"title":"KM 兑换凭证系统","version":"8.20.1"},"paths":{...199 条...},"components":{"schemas":{...192 个...}}}
```

判据：

- HTTP 200 + `application/json` + 约 345KB（体积本身就是判据，真规范不会是几百字节的兜底）
- body 可被 `json.load` 解析，`openapi` 以 `3.` 开头
- `components.securitySchemes` 为 `null`、顶层 `security` 缺省 —— 规范自己都没声明全局鉴权方案

### 2.2 Swagger UI 一并开放

```http
GET /docs HTTP/1.1
Host: czgpt.plus
```

```http
HTTP/1.1 200 OK
Content-Type: text/html
Content-Length: 1014

<title>KM 兑换凭证系统 - Swagger UI</title> ... url: '/openapi.json'
```

影响：匿名者可直接在浏览器里点 `Try it out` 对全部 227 个 operation 发真实请求，不需要自建客户端。这不是「读了个 JSON」，是把调试台交出去了。

### 2.3 对照：后台鉴权门真实存在（必须做，决定定级）

```http
GET /api/v1/admin/auth-check HTTP/1.1
Host: czgpt.plus
（不带 X-Admin-Token）
```

```http
HTTP/1.1 401 Unauthorized
Content-Length: 32

{"detail":"Invalid admin token"}
```

意义：证明后台接口本身有门。本条泄露的是**拓扑与参数契约**，不是「可直接调用的后台权限」。因此定级 high，写 «后台沦陷» 属虚假陈述。

同刻正控（排除整站鉴权失效）：`GET /api/v1/banner` → 200 / 97B 正常业务 JSON。

### 2.4 前端兜底凭据检查（决定能否从「面」升级为「权」）

`GET /static/admin.js` → 200 / 705773B，逐字：

```js
function token(){return localStorage.getItem('ADMIN_TOKEN')||''}
function hdr(){return {'X-Admin-Token': token()}}
```

结论：前端无默认 token、无 fallback 凭据。泄露价值 = 攻击面 + 参数契约 + 供应链通道，**不含现成凭据**。

## 3. 泄露内容清单（逐字取自规范）

上游兑换凭证导入通道（共 10 条）：

- `POST /api/v1/admin/credentials/import-text-987ai`（summary「Admin Import Credentials Text 987Ai」，body 说明「Plain text, one 987ai upstream code per line」）
- `POST /api/v1/admin/credentials/import-text-9977ai`
- `POST /api/v1/admin/credentials/import-text-gptpro`
- `POST /api/v1/admin/credentials/import-text-365plus`
- `POST /api/v1/admin/credentials/import-text-6661231-grok`
- `POST /api/v1/admin/credentials/import-text-activatecdk`
- `POST /api/v1/admin/credentials/import-text-quickplus`
- `POST /api/v1/admin/credentials/import-text-nitro`
- `POST /api/v1/admin/credentials/import-text-xiaolaowai`
- `POST /api/v1/admin/credentials/import-text-android-rc`
- 附带：`/api/v1/admin/credentials/query-text-987ai`、`-9977ai`、`POST .../import-xlsx`

凭据库全生命周期：

- `GET /api/v1/admin/credentials`（列表）
- `GET /api/v1/admin/credentials/{credential_id}/detail`
- `POST /api/v1/admin/credentials/{credential_id}/revoke`

导出链：

- `GET|POST /api/v1/admin/android-rc/credential-exports`
- `GET /api/v1/admin/android-rc/credential-exports/{batch_id}.xlsx`
- `POST .../credentials/restore-export`

账号与商户面：

- `PATCH /api/v1/admin/team-accounts/{account_id}/token`
- `GET .../{account_id}/members`
- `POST /api/v1/admin/resellers/{reseller_id}/reset-password`

配置与安全面：

- `GET|POST /api/v1/admin/system-configs`
- `GET /api/v1/admin/system-configs/{module}/{key}`
- `GET /api/v1/admin/security/auth-logs`
- `GET /api/v1/admin/security/bans`
- `GET /api/v1/admin/sse/notifications?token=`（token 走 query，会落日志）

高危调试入口：

- `POST /api/v1/admin/backend-api/inspect`
  body: `session` = 「Session JSON object/string, account detail URL, or raw accessToken」+ `account_id_override`
  —— 这是一个把任意 session/accessToken 交给后台代查的通道，等于把「拿到的上游凭据怎么用」也写清楚了

## 4. 为什么值得 high

1. 后台暴露面 180 条一次给全，省掉全部路径爆破
2. 每条 operation 的请求体 schema 与响应 schema 都在，参数枚举从「猜」变成「照抄」
3. 直接点名 10 条上游兑换凭证导入通道 + xlsx 导出链，把上游供应链结构交出去
4. `securitySchemes` 为空 + `/docs` 在线，等于给了一个匿名可交互的调试台
5. 但不构成后台权限（401 对照 + 前端无兜底凭据），所以不能写 critical

## 5. 失败 / 假阴性排查

| 现象 | 原因 |
|---|---|
| `curl: (35)` / 空响应 | 走了本地或平台 mitm 代理 → 加 `--noproxy '*'` |
| `/openapi.json` 302 到登录页 | 该实例给文档面加了门，本条不成立 |
| 200 但 body 只有几百字节 HTML | 是 SPA 兜底 200，不是规范；看 Content-Type 与 JSON 可解析性 |
| `/docs` 200 但 `url` 不是 `/openapi.json` | 可能指向外部 spec 或另一路径，顺着 grep 出来的 url 取 |
| 拿不到 admin 路径 | 先确认 `info.title` 与本条一致（同产品不同版本路由会变） |

## 6. 影响边界（必须如实写进报告）

- 未取得任何管理员 token、未读取任何业务数据、未触发任何写操作
- 泄露的是「接口拓扑 / 参数契约 / 供应链通道名」，不是数据
- 只有在前端 bundle 里 grep 到硬编码 token 或默认口令时，才可把结论升级为「后台管理权限」

## 7. 附带面：同站零鉴权批量查卡原语（不主张数据级命中）

```http
POST /api/v1/kami/status HTTP/1.1
Host: czgpt.plus
Content-Type: text/plain
Content-Length: 38

ZZQNONEXIST9911
ZZQNONEXIST9912
```

```http
HTTP/1.1 200 OK
Content-Type: application/json
Content-Length: 2185

[{"code":"ZZQNONEXIST9911","status":"not_found","is_distributed":false,"bound_email":null,...}, {...}]   // 每元素 43 字段
```

- 参数门真实：空 body → 422 / 82B `{"detail":[{"type":"missing","loc":["body"],"msg":"Field required"}]}`；GET → 405 / 31B ⇒ 不是通配兜底
- 返回 43 字段（`bound_email` / `bound_account_id` / `content` / `use_task_*` / `team_kick_*` / `qp_task_*` / `history_summary`），字段集与同族卡密站逐字段同名同序
- 用前端硬编码的公开样例卡（非真实卡密）各打一发 → 200 但 `status=not_found`、敏感字段全 null ⇒ **数据级未命中，本条不主张数据泄露**
- 价值：证明「卡号 → 归属邮箱/账号/使用状态」的查询原语对匿名开放，后续若有真实卡号即可直接放大