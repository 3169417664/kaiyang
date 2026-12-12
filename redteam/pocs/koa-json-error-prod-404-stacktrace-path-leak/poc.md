# Koa + koa-json-error 生产环境堆栈泄露（404 与 400 双通道）

## 一句话
Koa 服务把 `koa-json-error` 按默认选项挂在生产环境（`app.env` 非 production、未用 `format`
过滤 `stack`），于是：

1. 任意不存在的路径 → **404 JSON，`error.stack` 原文**；
2. 全局 body parser（`co-body`）撞上畸形 JSON → **400 JSON，同样带 stack**。

两条都零凭据、零输入构造。额外的实用价值：不同分支的 **状态码 + 响应体积** 稳定可区分，
可以直接当**内部路由枚举的差分信号**。

## 前置条件
- 目标是 Koa/Node.js 微服务，HTTPS(443) 可达。
- 不需要 Cookie / Token / 账号 / 验证码，也不需要预先知道任何真实路由。
- 本机有 TUN / fake-IP / 全局代理时 curl 一律加 `--noproxy '*'`（Windows 用 `curl.exe`），证书异常加 `-k`。
- 本机对该域名无真实 DNS 时走平台出口；**随机不存在的子域会 TLS EOF**，可用来排除"假连通/代理页"。

## 通道 A · 404 未知路径

```
GET /zz-none-50884-route HTTP/1.1
Host: <TARGET_HOST>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/130.0.0.0
Accept: */*
```

```
HTTP/1.1 404
Content-Type: application/json; charset=utf-8
Content-Length: 395
```

```json
{"error":{"type":"NotFoundError","message":"Not Found","stack":[
  "NotFoundError: Not Found",
  "at Object.throw (/opt/app/node_modules/koa/lib/context.js:97:11)",
  "at /opt/app/node_modules/koa-json-error/lib/middleware.js:52:58",
  "at runMicrotasks (<anonymous>)",
  "at processTicksAndRejections (node:internal/process/task_queues:96:5)",
  "at async metricsMiddleware (/opt/app/dist/api/server.js:59:9)"
]}}
```

直接读到：
- 框架：Koa + koa-json-error（`koa/lib/context.js`、`koa-json-error/lib/middleware.js`）
- 容器部署布局：应用在 `/opt/app`，产物在 `/opt/app/dist/api/`
- 业务代码位置与行号：`server.js:59`，中间件名 `metricsMiddleware`
- Node 运行时帧：`node:internal/process/task_queues`

## 通道 B · 400 畸形 JSON（同一配置的第二条泄露通道）

```
POST / HTTP/1.1
Host: <TARGET_HOST>
Content-Type: application/json
Content-Length: 1

{
```

```
HTTP/1.1 400
Content-Length: 706

{"error":{"type":"SyntaxError","message":"Unexpected end of JSON input","stack":[
  "SyntaxError: Unexpected end of JSON input",
  "at JSON.parse (<anonymous>)",
  "at parse (/opt/app/node_modules/co-body/lib/json.js:...)"
]}}
```

意义：body parser 是**全局挂载、先于路由**执行的，所以即使根路径没有任何业务 handler，
也能拿到一段带绝对路径的堆栈；且 400 分支的体积通常明显大于 404 锚点（实测 706B vs 395B）。

## 进阶 · 用 404/400 差分枚举内部路由

同一 host 上：

| 情形 | 状态码 | 体积 |
|---|---|---|
| 路径未注册（随机路径） | 404 | 固定锚点（实测 374B / 395B / 424B / 440B，视代码基） |
| 路径已注册，handler/参数校验抛错 | 400 或其它 4xx | 明显不同（实测 706B / 7xxB） |

于是 **POST 合法 JSON `{}` 并比较 (status, Content-Length)** 就能判断路由是否存在。
更好的判据：看 `stack` 的顶层帧——仍是 `koa/lib/context.js:97`（NotFound）说明未命中；
换成了业务文件或下游调用帧说明已命中。

建议流程：
1. 现取两个锚点：随机路径 GET 的体积；`POST /` 发畸形 JSON 的体积。
2. 候选路由逐个 `POST {}`，记录 (status, size)。
3. `404 + 体积等于锚点` → 未注册；`400/4xx + 体积不同` → 已注册。
4. 再对照 stack 中出现的业务文件名/行号，判断属于哪个模块。

> 体积锚点随服务版本与代码变化，**必须每次现取**，不要套用本文的数字。

## 多实例对照（同一机制，不同代码基）

| 服务形态 | 404 体积 | stack 尾部（应用自身帧） | 备注 |
|---|---|---|---|
| processor 型（`dist/api`） | 395B | `at async metricsMiddleware (/opt/app/dist/api/server.js:59:9)` | 两台同代码基主机响应**逐字节相同** |
| processor 型 · 另一版本（`dist/api`） | **440B** | `at async metricsMiddleware (/opt/app/dist/api/server.js:79:9)` + `at async /opt/app/dist/api/server.js:35:17` | tivity-integration 实例；/callback 与 /metrics 是唯二非该体积的路径 |
| public-api 型 | 424B | `... (/opt/app/dist/public-api/public-server.js:...)` | 响应头带 `AWSALB` / `AWSALBCORS`，即位于 AWS ALB 之后 |
| stream 型 | 374B | `... (/opt/app/dist/src/api/server.js:59:9)` | 同机制的另一实例 |

用途：体积 + stack 尾部文件名可以把"同一份代码基"批量归并——两台响应逐字节相同即同一镜像，
后续一处结论可横向复制到另一台；尾部文件不同则分属不同代码基，需各自建画像。
注意同一 `dist/api/server.js` 也可能存在**行号漂移**（59 → 79 + 新增 35 帧），说明代码基同源但版本不同，
此时以体积锚点为准做区分。

## 规模化验证（判断"全局中间件行为"而非单路径特例）

对候选词表做前缀/方法矩阵（如 131 词 × `/api/`、`/v1/` 前缀 × GET/POST），逐条记录
`(status, Content-Length)`：

- 786 条请求中除 `/callback`、`/metrics` 外**全部**返回同一个 440B 栈 → 全局错误处理中间件行为，
  可放心把 440B 当作该 host 的"未命中"基线；
- 少数路径返回不同体积/内容 → 真实注册路由或另有中间件拦截，优先深挖这几条。

## 阴性对照（必做）

- **随机不存在的子域**：`GET https://zz-none-50884.<apex>/` → TLS EOF（`SSLEOFError: UNEXPECTED_EOF`）。
  证明上面 404 是真实服务回显，不是本地代理/TUN 造的假连通页。
- **同域其它服务/网关**同一随机路径：回极短 `text/plain` 或 HTML → 堆栈来自本服务自身中间件，
  不是边缘统一错误页，判定成立；若所有服务都回同一份 stack → 价值降级为"Koa 指纹/非生产模式"。

## 判据速记

```
404 + application/json + {"error":{"type":"NotFoundError","stack":[
      .../node_modules/koa... , /opt/app/...:行号 ]}}          → 命中
400 + {"error":{"type":"SyntaxError","stack":[... co-body/lib/json.js ...]}} → 同一配置的第二通道
只有 "Not Found" 短文本 / {error:{message}} 无 stack           → 未命中，别浪费时间
```

## 为什么能成立
`koa-json-error` 默认 `format` 原样返回 `err.stack`；Koa 的 `app.env` 默认是 `development`
（未显式设置 `NODE_ENV=production`），或虽设置了但 json-error 未按 env 裁剪 stack。

## 后续利用方向
1. 依赖/版本指纹 → 匹配 koa / koa-json-error / node 已知问题。
2. `/opt/app` 部署布局与 `dist/` 目录 → 推断业务模块与路由命名，供目录/路由爆破。
3. 中间件名（如 `metricsMiddleware`）→ 是否存在监控/指标面，再单独探 `/metrics` 类端点。
4. 用上面的 400/404 差分信号枚举内部路由（本例最直接的下游动作）。
5. 多主机 stack 逐字节比对 → 归并同一代码基，在一处发现的问题横向复制。

## 失败常见原因
- **404 但 body 只有 "Not Found" / 极短纯文本**：已设 `env=production` 或 `format` 过滤了 stack →
  此面关闭，停止试变体。
- **返回 200/302/HTML 营销页**：路径被前端路由或 CDN 规则接管 → 换带随机后缀的路径（`/zz-none-<rand>`）。
- **全站 403/000**：WAF/CDN 拦截或 DNS 被劫持/本地 fake-IP → 用 DoH 取真实 A 再 `--resolve` 钉住，
  先确认不是本地代理问题。
- **400 但无 stack**：body parser 使用自定义 error handler。
- 不要把 stack 里的 `/opt/app/...` 当可访问 URL，它只是源码路径与版本线索。

## 风险边界
泄露内容为容器内绝对路径、依赖文件名、行号与中间件命名，**不含凭据、Token 或用户数据**。
危害限于技术栈/部署结构暴露与路由枚举辅助，单独定级 low；只有当它把后续未授权接口/凭据泄露
串起来时才升级。