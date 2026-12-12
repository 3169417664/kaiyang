# 客户端埋点上报端点 `/events` 未鉴权写入（CloudFront → API Gateway）

## 1. 结论与边界

| 项 | 结论 |
|---|---|
| 入口 | `https://<埋点子域>/events`（本例 `tk.<主域>`，CDN 解析直达 CloudFront） |
| 鉴权 | 无 Cookie / 无 API key / 无签名 / 无 referer / 无 IP 限制 |
| 方法 | 仅 `POST`（`GET` → 404 `{"message":"Not Found"}`，无匿名读取路由） |
| 成功回显 | `HTTP/2 204` 空体；响应头 `apigw-requestid: <id>`、`x-cache: Miss from cloudfront` |
| CORS | `access-control-allow-origin: *`，`allow-methods: OPTIONS,POST`（任意站点可浏览器内跨域提交） |
| 影响 | **埋点/统计管道数据完整性污染**（伪造事件、污染报表与归因），未见读取面、注入或接管原语 |
| 定性 | low；该端点形态上是“公开客户端埋点入口”，报告时须写明“写侧开放是该类设计的常见形态，但无任何限流/来源校验” |

## 2. 前置条件

- 能解析并直连埋点子域（本例 DNS 直接指向 CloudFront，不需要绕前置 Cloudflare）。
- 本机若配置了 HTTP 代理，**必须 `--noproxy '*'`**，否则流量被拉回 CFA/WAF 后可能撞挑战或返回伪 5xx，造成假阴性。
- 无需任何账号/凭据。

## 3. 找上报端点（前端取证）

```bash
# 1) 站点首页引用的追踪脚本
curl -sS --noproxy '*' -o mgtk.js "https://<埋点子域>/mgtk/js/dist/mgtk@latest.min.js"
ls -l mgtk.js          # 本例 200 / 19348B

# 2) 脚本里找上报 URL
grep -oE '.{0,60}(apiUrl|/events|collect|sendBeacon)[^,;]{0,80}' mgtk.js | head
```

MGTK 这类 SDK 的 `apiUrl` 通常拼成 `<origin>/events`，与页面埋点 `et`（event type）、`page`、`ts` 字段一起 POST。

## 4. 最小验证（canary，一条）

```bash
# 3) 写入一条带唯一标记的事件
curl -sS -D - -o /dev/null --noproxy '*' \
  -X POST "https://<埋点子域>/events" \
  -H 'Content-Type: application/json' \
  --data '{"events":[{"et":"artex-<随机串>","page":"/","ts":<unix_ts>}]}'
```

判据：

```
HTTP/2 204
apigw-requestid: GrmWHjV8oAMEapQ=
x-cache: Miss from cloudfront
```

- `204` + `apigw-requestid` ⇒ 已被 CloudFront 转发到 API Gateway 且后端未拒绝（异步落库的典型形态）。
- `403 Forbidden` / `401` ⇒ 该 behavior 有签名（如 CloudFront signed URL / OAC + API key），本结论不成立。
- `x-cache: Hit ...` 且无 apigw-requestid ⇒ 命中缓存，请换唯一 `et` 重测。

## 5. CORS 判定

```bash
curl -sS -D - -o /dev/null --noproxy '*' \
  -X OPTIONS "https://<埋点子域>/events" \
  -H 'Origin: https://evil.example' \
  -H 'Access-Control-Request-Method: POST'
```

期望：

```
HTTP/2 204
access-control-allow-origin: *
access-control-allow-methods: OPTIONS,POST
access-control-max-age: 86400
```

有 `*` 且允许 POST ⇒ 任意第三方页面可在访客浏览器里静默提交事件（不依赖 CORS 预检失败）。

## 6. 有无读取面（必须做，决定评级）

```bash
curl -sS -D - --noproxy '*' "https://<埋点子域>/events"
# 本例：HTTP/2 404  {"message":"Not Found"}
```

同时试 `GET /events?limit=1`、`/events/<id>`、`/stats`、`/health`。全部 404/403 ⇒ 仅“盲写”，不能回读注入数据，也无从据此升级。

## 7. 体量探测（可选，谨慎）

一次 POST 300 条（约 84KB）仍返回 204，说明服务端不校验条数与总字节。**只做一次最小体量探测即可**，不要持续灌数据——这属于对生产统计的污染。

## 8. 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 连接超时 / TLS 错误 / 返回 WAF 挑战页 | 走了本机代理或解析到了前置 WAF 域名 → 加 `--noproxy '*'`，必要时 `--resolve <域>:443:<边缘IP>` |
| 403 `{"message":"Forbidden"}` | behavior 挂了签名或 API key 校验 |
| 400 参数错误 | 字段名与 SDK 实际不符，回 `mgtk.js` 里看字段（`et/page/ts/...`） |
| 204 但监控无数据 | 事件被后端异步丢弃（字段不合法/去重）→ 换更贴近真实埋点的 `et` 与 `page` |
| 302 到登录页 | 打错主机名，进入了业务站点而不是埋点子域 |

## 9. 报告口径建议

- 写清“**写侧开放**”与“**无读取面**”两个事实，避免被误读为可篡改后端数据或可横向。
- 影响表述定位在“数据完整性 / 统计污染 / 归因操纵”，不要夸大成“可注入脚本”或“可接管”。
- 若客户认为客户端埋点本就公开，则退到“缺限流 + CORS `*` + 无来源校验”的加固建议（API key、WAF 速率限制、来源白名单、字段 schema 校验）。