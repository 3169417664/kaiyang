# GoFrame BaseAuthorityMiddleware 只绑 /admin/*：非 /admin 前缀的已注册 handler 零身份层

## 1. 缺陷本质

同一个 GoFrame 进程里，管理端鉴权中间件（`BaseAuthorityMiddleware`）用 `BindMiddleware`
**只挂到 `/admin/*` 前缀**。任何注册在其它前缀下的 handler（框架内置/实验/代理 handler）
完全不经过身份层，请求直接进入 handler 内部逻辑。

它既不是"路由未注册"（那是 9B 默认 404），也不是"全站放行"——是**中间件挂载作用域缺口**。

## 2. 前置条件

- 目标为 GoFrame HTTP Server（响应头 `Server: GoFrame HTTP Server`），且存在 `/admin/*` 后台。
- 零账号 / 零 Cookie / 零 Authorization / 零请求体。
- **必须** `curl -sS --noproxy '*' -m 15` 直连（走代理会改 TLS 指纹或改写响应）；
  串行 ≥3.4s，零并发，不跟随跳转。

## 3. 判据基线（先做，防 WAF 伪造 200）

```
GET /admin/zzz-noexist-<rand>   → 期望 401 / 41B {"code":1001,"message":"登陆失效～"}
GET /admin/base/open/captcha    → 期望 200 / ~332B（SVG base64，captchaId 每发变，md5 变化属预期）
GET /zzz-noexist-<rand>         → 期望 404 / 9B "Not Found"
```

三档（401/41B、200/332B、404/9B）都稳定后才继续，否则无法排除拦截层伪装。
长跑时每 20 发复跑一次 `/admin/base/open/captcha`，校验判据未漂移。

## 4. 主证据：非 /admin 前缀零凭据直达

```
GET /app/base/comm/eps HTTP/1.1
Host: <IP>:<port>
（无 Cookie / 无 Authorization / 无 body）
```

实测：`200` + `Content-Type: application/json` + `Server: GoFrame HTTP Server`，body 为 AppEPS 路由表 JSON：

```json
{"code":1000,"message":"BaseResMessage","data":{"base":[{"api":[{"dts":"","method":"GET",
 "module":"base","path":"/eps","prefix":"/app/base/comm","summary":"eps","tag":""}],
 "columns":null,"module":"base","prefix":"/app/base/comm"}]}}
```

232B / md5 `b33f36bf1d6b91b2ab930537f5c0026f`。同机另一端口同路径**逐字节相同**
（仅 Trace-Id / Date 不同）⇒ 不是单实例配置失误。

> **诚实边界**：`creatAppEPS` 的过滤规则是 `routeSplite[1]=="app"` 且长度 ≥5，
> `/app/base/comm/eps` 只命中自身一条，所以泄露**量**很小。
> 它的证据价值在**机制**：非 `/admin` 前缀确实完全不经 `BaseAuthorityMiddleware`。
> 对照：`/admin/base/open/eps` 在同类实例上可回 200 与数百条路由（那是另一个已单独记录的出口）。

## 5. 逐个 handler 佐证（同批）

| 端点 | 结果 | 说明 |
|---|---|---|
| `GET /status`、`GET /endpoint` | `200/28B {"detail":"Carid is empty."}` | handler 已执行到取 Session carid 那一步，之前**无任何身份校验分支** |
| `GET /api/auth/csrf` | `200/26B {"csrfToken":"csrf-token"}` | **硬编码常量桩**，不是真实签发 |
| `GET /v1/initialize` | `200/16B {"success":true}` | AB 实验族 handler 对匿名 GET 返回成功语义 |
| `GET /v1/rgstr` | `200/2B {}` | 同上（GET 语义已通，POST 写语义未验证） |
| `GET /auth/logintoken` | `200/29465B text/html` | 上游第三方登录页被服务端抓回本域匿名分发（登录页托管/钓鱼面放大） |
| `GET /file-<id>` | `404/223B` S3 风格 XML 错误页 | `/file-{fileid}` 已注册并反代到对象存储上游（≠ GoFrame 9B 默认 404） |
| `GET /_next/1` | `200/2B {}` | `/_next/*` 通配 handler 匿名可达（与 `/backend-api`、`/public-api` 的 carid 校验不同源） |

**跨端口对照（关键）**：`/status`、`/endpoint` 在 :8300 是 `200/28B`，在 :38300 是 `9B 404`
⇒ 模块差异，排除"全站放行"。

## 6. 阴性对照（同批命令，证明不是全站裸奔）

- **未挂/仅 POST**：`/carpage`、`/auth/oauth` → 两端口均 9B 404；
  `/dapib/1`、`/v2/1`、`/fc/1` → 两端口**全部 9B**（源码注册但线上未挂）。
- **302 → `/user-new/`**：`/auth/logout`、`/backend-api/models`、`/api/auth/signout`
  （usertoken 为空时跳登录，与源码一致）。
- **401 但不是 41B**：`/public-api/models` → 一侧 `401/58B`
  「Authentication credentials were not provided.」，另一侧 `401/57B`
  「Your login has expired, please log in again.」
  ⇒ carid 校验是**逐 handler 实现**，不是统一中间件——这正好解释了为什么有的 handler 裸奔、有的不裸奔。
- `/admin/share/*` 三条（token_usage/stats、update/version、statisics/getStatisics）均 `401/41B`
  ⇒ 该实例确实挂了 JWT，只是 eps 表残缺（不是模块缺失）。

## 7. 影响与升级路径

- 本体是**鉴权作用域缺口**：任何后续注册到非 `/admin` 前缀的业务 handler
  （本轮已见 `/status`、`/endpoint`、`/v1/*`、`/_next/*`、`/file-{id}`、`/auth/logintoken`）
  都自动位于零身份层。
- 定 **medium**：唯一"数据回显"是 AppEPS 仅含自身 1 条，量小；属结构性暴露面放大，
  不是已拿到的数据泄露。
- **升级方向**：在这些裸 handler 里挑带参数/带 body 的——
  `/file-{fileid}` 的对象遍历（改 id 看是否回他人文件）、`/v1/*` 的 POST 写语义、
  实验端点的回显；拿到真实数据或写能力即可上 high/critical。

## 8. 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| `/app/base/comm/eps` 返回 401/41B | 该实例把中间件挂到了全局或该前缀；本条不成立 |
| 返回 9B 默认 404 | AppEPS 出口未注册（版本差异）或打错端口；换另一端口/模块复核 |
| 全部路径都 200 大页面 | 打到 SPA/反代兜底，不是 GoFrame 原生 handler；看 `Server` 头与 body 结构 |
| 401/41B 与 200 交替出现 | 有 IP 级风控插话；降到 ≥5s/发并复跑基线三档 |
| 走代理后全 404/000 | 代理改写或 TLS 指纹被拦；改 `--noproxy '*'` 直连源站 IP |
| `/status` 回 9B 而不是 Carid is empty | 该模块不在此端口；先确认端口对应的应用模块集 |

## 9. 检索词

GoFrame、BaseAuthorityMiddleware、BindMiddleware、中间件作用域、/admin 前缀、AppEPS、creatAppEPS、
creatAdminEPS、/app/base/comm/eps、路由表泄露、Carid is empty、/v1/initialize、/auth/logintoken、
auth-bypass、scope gap