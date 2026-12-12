# consent 公开 API：任意 Origin 反射的 CORS 配置（跨源驱动 consent 注入）

## 0. 前置条件
- 零账号 / 零 Token / 零 Cookie。
- consent 应用在 Front Door 上完全隐藏：`https://consent.<TARGET>/...` 返回 404 默认页（大 HTML + `x-azure-ref`）。
- 需拿到源站 / App Gateway 主机名（本例 `appgweast.<TARGET>`），用 `Host: consent.<TARGET>` 直达。
- 本机挂代理/代理池时必须 `curl --noproxy '*'`，否则代理页会造出假 200/假响应头。

## 1. 预检：判定 Allow-Origin 是否按请求反射
```http
OPTIONS /v1/public/pull-transfer-consent HTTP/2
Host: consent.<TARGET>
Origin: https://evil.example
Access-Control-Request-Method: POST
Access-Control-Request-Headers: content-type
```
```text
HTTP/2 200
access-control-allow-origin: https://evil.example
access-control-allow-methods: GET,POST,PUT,DELETE,PATCH,OPTIONS
access-control-allow-headers: content-type,authorization,x-token,x-origin,refresh-token
vary: Origin
```
- `Allow-Origin` 等于请求里的 Origin（换成任意随机 Origin 仍回显）⇒ 反射型配置错误。
- `Allow-Methods` 全开、`Allow-Headers` 直通鉴权头（authorization/x-token/refresh-token）。
- `vary: Origin` 是可缓存的反射实现特征（不是写死 `*`）。

## 2. 实际跨源请求 + 响应头可读性
```http
POST /v1/public/pull-transfer-consent HTTP/2
Host: consent.<TARGET>
Origin: https://evil.example
Content-Type: application/json

{"dni":"1","identifier":"i","wallet_id":"w","state":"st"}
```
```text
HTTP/2 201
access-control-allow-origin: https://evil.example
access-control-expose-headers: *
vary: Origin
```
- `Expose-Headers: *` ⇒ 第三方页面可读回全部自定义响应头。
- 无 `access-control-allow-credentials: true` ⇒ 浏览器不会携带目标站 Cookie；但该接口本身无鉴权，跨源「无凭据调用 + 读回响应」已足够。

## 3. 判据速查

| 现象 | 含义 |
|---|---|
| `Allow-Origin` == 请求 Origin（任意随机值） | 反射成立（本条命中） |
| `Allow-Origin: *` 且不随 Origin 变 | 通配而非反射，需另行评估 |
| 预检 405/无 Allow-Methods | CORS 未放行该方法，改用简单请求或换端点 |
| `Allow-Credentials: true` 缺失 | 不能带 Cookie；仅对无鉴权/凭据在 URL 或 body 的接口有跨源利用价值 |
| 直接打 consent 域得 404 大 HTML + `x-azure-ref` | 边缘挡住；换源站主机 + Host 头，不是 CORS 不存在 |

## 4. 常见失败原因
- 挂了系统代理 / fake-ip：拿到代理页，响应头是代理的 → 一律 `--noproxy '*'`。
- 只发 GET 简单请求：看不到预检；必须显式 `Access-Control-Request-Method: POST`。
- 只带 `Origin`、不带 `Access-Control-Request-Method/Headers`：多数网关不回 Allow-*，被误判为「未配置」。
- 用 `credentials: 'include'` 的浏览器 PoC：无 `Allow-Credentials` 会被浏览器拒绝，别把它当漏洞不存在。
- 打的是 Front Door 域名而非源站 + Host：404 默认页，永远测不出应用层 CORS。

## 5. 影响
任意第三方网页可在受害者浏览器内跨源调用 `/v1/public/pull-transfer-consent`（无需凭据）并读回响应，把该端点的「未授权 consent 注入」升级为可被恶意页面驱动的跨站攻击；配合同应用的 DNI 存在性 oracle 可自动挑选目标客户，形成「选目标 → 注入拉款授权会话」的完整跨站链。端点自身亦有按 DNI 限速（同 DNI 连续 6 次 201，第 7 次起 429），批量利用需控制节奏。