# /payments/gmpay/v1/* 边缘注册地图（GMPay v2.0.0 + Caddy）

## 结论
前端反代不是「前缀级放行」，是 **method + path 精确白名单**。目标实例只开 2 条：
- `GET|HEAD /payments/gmpay/v1/config` → 后端 200 / 544B
- `POST /payments/gmpay/v1/order/create-transaction` → 后端 401 / 126B `signature verification failed`

源码 `src/route/router.go` 该组注册 4 条，另两条（`POST /payments/okpay/v1/notify`、`GET|POST /payments/epay/v1/order/create-transaction/submit.php`，**两条都无鉴权中间件**）在边缘被 404/0B 吃掉 —— 想打这两个匿名面，先确认边缘是否放行，否则全是假阴性。

## 两档判据（唯一可信的区分方式）
```bash
UA="$ARTEX_UA"; H='https://<cashier-host>'
C=(--noproxy '*' -sk -m 20 -A "$UA")
# 阳性档：后端（Go/Echo）—— 必带 via: 1.1 Caddy + x-request-id + content-type: application/json
curl "${C[@]}" -D - -o /dev/null "$H/payments/gmpay/v1/config"
# 阴性档：Caddy 边缘吃掉 —— server: Caddy，无 via、无 x-request-id、content-length: 0、无 content-type
curl "${C[@]}" -D - -o /dev/null "$H/payments/gmpay/v1/zzq<rand>"
```
`content-length: 0` + 只有 `server: Caddy` = **请求根本没到后端**，与 Go 侧的 `404/106B {"status_code":404,"message":"Not Found"}` 是两回事。

## 关键判据：同路径换 method
| 探针 | 结果 | 说明 |
|---|---|---|
| `HEAD /payments/gmpay/v1/config` | **405 / 115B / via + x-request-id** | method 参与匹配；HEAD 被放行，命中 Echo 层 Method Not Allowed |
| `POST /payments/gmpay/v1/config` | 404 / 0B / 仅 Caddy | 同路径换 POST 即被边缘拒 |
| `GET /payments/gmpay/v1/order/create-transaction` | 404 / 0B / 仅 Caddy | 后端只注册 POST，若整前缀放行应当是 405 |
| `POST /payments/gmpay/v1/order/create-transaction/` | 404 / 0B / 仅 Caddy | 尾斜杠不在白名单 |
| `GET /payments/gmpay/v1/order/create-transaction` + `X-HTTP-Method-Override: POST` | 404 / 0B / 仅 Caddy | method override 对边缘无效 |
| `OPTIONS /payments/gmpay/v1/config` | 404 / 0B / 仅 Caddy | 无 CORS 预检放行 |

⇒ **只要你在打 `/payments/*` 的某个候选端点，先看响应头**：有 `via: 1.1 Caddy` 才算「这个端点存在且被放行」；只有 `server: Caddy` + 0B 是「边缘没有这条规则」，换个前缀/换条路，别在它上面调 payload。

## 大小写变体特例（无害但判据新颖）
`GET /Payments/GMPay/v1/config` → **200 / 7808B / text/html / via:1.1 Caddy** = SPA index.html。
机制：Caddy 路径匹配 **case-insensitive** 命中白名单规则并转发；Echo 路由 **case-sensitive** 未命中；Go 侧 SPA fallback 的 deny 前缀列表（`/api`、`/admin/api`、`/payments`、`/pay`，见 `src/util/http/spa.go`）**同样 case-sensitive** → 没拦住 → 吐 index.html。
⇒ 不构成数据外泄，但说明「边缘放行 ≠ 后端路由命中」，也说明 SPA 拦截面存在大小写缝隙（仅回吐静态壳）。

## 前端产物侧无商户面
grep 全部 GMPay bundle（`_trade_id-*.js`、`route-*.js`、`integrations-*.js`、`search-provider-*.js` 与 `/cashier` SPA chunk），`/payments/*` 字面量只有 4 条：
`GET /gmpay/v1/config`、`POST /gmpay/v1/order/create-transaction`、`POST /epay/v1/order/create-transaction/submit.php`（+ 同路径 GET）、`POST /okpay/v1/notify`。
**没有**结算/商户/提现/对账/费率任何字面量 —— 前端静态抽不出来的东西，别靠猜路径去撞边缘（撞了也是 0B 假阴性）。

## create-transaction 无 pid oracle
空体 `{}`、任意 pid、任意长度 **全部** 401 / 126B `signature verification failed`，逐字节同长同构。
源码 `src/middleware/check_sign.go`：先 `io.ReadAll(body)` → 解析 → 取 `pid` → 查 `api_keys` 行 → HMAC-SHA256(sorted_params, secret_key) 比对 → 再查 IP 白名单。**先验签后查商户**，所以没有「pid 存在/不存在」的分层，不能匿名枚举商户。

## 公开 config 不含凭证
`GET /payments/gmpay/v1/config` 200/544B 只回 `supported_assets`（network/tokens）、`site`（cashier_name/logo/website_title）、`epay`（default_token/currency/network）、`okpay{enabled, allow_tokens}`、`version`。
源码 `GetPublicConfig` 里 `okpay.ShopID/ShopToken/APIURL/CallbackURL/ReturnURL/TimeoutSeconds` **仅当 `ctx.Get(middleware.AdminUserIDKey) != nil` 时才填** —— 即只有走 `/admin/api/v1/config`（CheckAdminJWT 后）才会带凭证。公开档确认无密钥。

## 失败/误判常见原因
- 把 Caddy 的 `404 / 0B` 当成「端点不存在」就收手 → 实际上它可能只是**边缘没放行**，后端有但打不到；反过来把 `via` 缺失的 200 当业务响应也是错的。
- 只测一条 config 就外推整前缀 → 本条的由来。
- 走平台/本机代理 → 000 / TLS EOF / 响应被改写（务必 `--noproxy '*'`）。
- 用 GET 打只注册 POST 的写接口 → 边缘 404/0B，误判为「写面不可达」。

## 边界
本条只证「哪些路径能穿到后端」，不含任何越权/数据读取结论；config 是匿名公开设计（品牌展示用），不构成漏洞。写接口被 CheckApiSign 前置拦住，无密钥时这条链到此为止。