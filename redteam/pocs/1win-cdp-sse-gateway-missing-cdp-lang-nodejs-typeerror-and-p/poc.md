# 1win CDP SSE 网关：缺 CDP-LANG 时回吐 Node.js 未捕获异常原文；CDP-PLATFORM 白名单与官方 SDK 契约不一致

## 适用面 / 指纹（换目标先对这三条）
- 路径族：`/cdp/sse-gateway/v1/stream/events`、`/cdp/api-gateway/v1/notifications`、`/cdp/v1/loyalty-cards`，令牌签发在 `/api/mobile-gateway/v1/notificationsGetCdpAuthToken`。
- 响应头指纹：Cloudflare 前置 → Caddy（`via: 1.1 Caddy`），源站 `server: Oneresty`；主域历史源站 82.198.43.15 / 82.198.44.15。
- 前端指纹：官方 SDK chunk（本版本 `src-EpkfCSeQ.js`）里 `connect()` 调用必带 `CDP-PLATFORM = this.options.getPlatform()`，`ClientPlatformType` 生成 `BROWSER / PWA / CORDOVA`。

## 前置条件
1. 一枚有效的站点账号会话（一次性账号即可），用于换 `cdpAuthToken`；该 token 的 `sub` 决定后续所有 CDP 数据归属。
2. `cdpAuthToken` 必须现取（ES256，payload 含 `sub=<userId>`、`tenantId`、`exp` 默认 24h）；过期一律 401|39。
3. 必须直连：`curl --noproxy '*'`。平台/本机 mitm 代理对该目标 TLS 不通（curl 000）。
4. IPv4 出口常被 IP 级硬封（403 / 13B / 响应头 `x-cut-me-mick`），此时改走 IPv6 干净链路 `--resolve 1win.com:443:[2606:4700::6810:85e5]`，或 `--resolve` 到源站 82.198.43.15 + `-k`。
5. SSE 必须 `-N`（禁用缓冲），串行 ≤1 req/s。

## 复现步骤

### ① 取得合法 CDP token（合法性基线，必须先做）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
R='--resolve 1win.com:443:[2606:4700::6810:85e5]'
curl -6 -sS --noproxy '*' $R -A "$UA" -b jar.txt -D - \
  "https://1win.com/api/mobile-gateway/v1/notificationsGetCdpAuthToken?authToken=<session-id>"
```
判据：`200`，约 327B，`{"cdpAuthToken":"eyJhbGciOiJFUzI1NiIs...","expiresAt":"..."}`。
若回 401/39：会话无效或 `authToken` 与 Cookie 不匹配，先修会话，后面全部结论无效。

### ② 主判据：不带 CDP-LANG
```bash
curl -6 -sS -N --noproxy '*' $R -A "$UA" \
  -H "Authorization: Bearer $TOK" \
  "https://1win.com/cdp/sse-gateway/v1/stream/events"
```
命中（本实例逐字回显）：
```
HTTP 200
\nevent: error\nid: 1\ndata: Cannot read properties of undefined (reading 'substring')\n\n
```
含义：请求已通过 token 鉴权（否则是 `401 | 39B`），在“读取缺失请求头”阶段抛 TypeError，且未捕获异常原文被直接写进 SSE `data:`。

### ③ 对照：补 CDP-LANG，排除“鉴权失败/服务不可用”
```bash
curl -6 -sS -N --noproxy '*' $R -A "$UA" \
  -H "Authorization: Bearer $TOK" -H "CDP-LANG: en" \
  "https://1win.com/cdp/sse-gateway/v1/stream/events"
```
判据：`200`，约 899B，正常出流：
```
event: NewUserNotificationEvent
id: 1
retry: 20000
data: {"countNewNotifications":1}

event: PopUpUserEvent
id: 2
data: {"id":"...","type":"bonus-accrued","content":{"language":"id"},"isCritical":false}
```
⇒ ②的报错是读缺失头的 TypeError，不是鉴权或路由问题。

### ④ 第二缺陷：CDP-PLATFORM 白名单与官方 SDK 契约不一致
```bash
curl -6 -sS -N --noproxy '*' $R -A "$UA" \
  -H "Authorization: Bearer $TOK" -H "CDP-LANG: en" -H "CDP-PLATFORM: web" \
  "https://1win.com/cdp/sse-gateway/v1/stream/events"
```
判据：`200`，55B，`event: error` / `data: invalid header cdp-platform`。
本实例实测 `web / android / ios / 1win / Web` 全部同形 55B；而官方 SDK 的合法取值是 `BROWSER / PWA / CORDOVA`。
⇒ 合法前端也建不了流，属功能性契约缺陷（不是绕过）。

## 判据汇总（缺一条都会误判）
| 观察 | 结论 |
|---|---|
| 无 CDP-LANG → 200 + `data: Cannot read properties of undefined (reading 'substring')` | 异常原文回吐成立 |
| 同 token 补 CDP-LANG → 200/899B 正常 SSE | 排除 401/路由/网关故障 |
| CDP-PLATFORM 任意值 → 200/55B `invalid header cdp-platform` | 服务端白名单与 SDK 契约不一致 |
| 无 token / 伪造 token → 401 \| 39B | 鉴权健全，本条不是认证绕过 |

## 影响边界（不要夸大）
- 只泄露实现细节（Node.js TypeError 原文 + 头名校验逻辑），未泄露栈、路径、配置或他人数据。
- SSE、`/cdp/api-gateway/v1/notifications`（200/1058B 本人通知）、`/cdp/v1/loyalty-cards`（200/183398B PKPass）均严格按 token 的 `sub` 返回本人数据。
- 23 种伪造 token（`alg=none`、HS256、改 payload 保留原签名、内嵌自签 jwk、kid 遍历、jku）全部 `401 | 39B` ⇒ 验签健全。
- 因此定 low：实现细节泄露 + 功能性缺陷，不构成认证绕过/越权。

## 证伪条件
- 缺 CDP-LANG 时返回 401/403，或返回纯文本错误码而非上述 Node.js 异常字符串 → 缺陷 1 不成立。
- CDP-PLATFORM 任一值（含 BROWSER/PWA/CORDOVA）可正常建流 → 缺陷 2 不成立。

## 常见失败原因
1. 没加 `--noproxy '*'` → 代理 TLS 不通，curl 000 或响应被改写（本目标第一假阴性来源）。
2. IPv4 出口被硬封：403 / 13B / `x-cut-me-mick` → 换 IPv6 或源站 `--resolve`。
3. token 过期或 `sub` 与 Cookie 会话不一致 → 全程 401|39，被误判为“接口不存在”。
4. 未用 `-N`：SSE 被 curl 缓冲，看起来“没有回显”。
5. 用浏览器/前端直接试：SDK 强制带 CDP-PLATFORM，反而先撞 55B 的 `invalid header cdp-platform`，掩盖缺陷 1。