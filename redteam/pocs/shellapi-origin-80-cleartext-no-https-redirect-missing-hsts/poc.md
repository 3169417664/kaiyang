# 源站 :80 明文通道不强制 HTTPS：口令明文提交即被比对 / HSTS 只写在 HTML 上（并构成 CDN 边缘旁路）

## 适用面 / 前置
- New API / one-api 系定制 fork：响应头带 `X-Shellapi-Request-Id`，`GET /api/status` 回 `data.version / start_time / instanceId`，`/api/user/epin/notify` 一类接口存在。
- nginx 直接前置并终结 TLS，应用与静态件同机。
- **关键前提**：某个同族子域的 A 记录直指源站 IP，不经 CDN。没有这一条，本条不成立。
- 零凭据；一次错口令尝试即可判定。全程 `curl --noproxy '*'` 直连。

## 0) 决定性前置：这个子域到底走不走 CDN
```bash
getent ahostsv4 code.<brand>        # → <ORIGIN_IP>（源站，非 CDN 段）
getent ahostsv4 code.<main-brand>   # → 188.114.96.3 / 188.114.97.3（Cloudflare 边缘）
```
同一个产品族里，主站域名解析到 Cloudflare，而 `code.<brand>` 直接解析到源站 IP。**这就是旁路的来源**：所有打在 `code.<brand>` 上的请求根本不经过 CDN。

误判防护：只比对一个域名会得出「有 CDN 保护」的错误结论；必须把族内子域逐个 `getent` 比对，找出发往源站 IP 的那一个。

## 1) :80 首页：直接给应用，且不做 HTTPS 升级
```http
GET http://code.<brand>/ HTTP/1.1
Host: code.<brand>
```
```
HTTP/1.1 200 OK
Server: nginx
Content-Type: text/html
Content-Length: 358021
Strict-Transport-Security: max-age=31536000
Alt-Svc: quic=":443"; h3=":443"; ...
（无 Location / 无 301 / 无 308）
```
即：HTTP 明文口直接把整个 SPA 吐出来，不跳 HTTPS。

## 2) 关键对照：nginx 有重定向规则，唯独不跳 HTTPS
```bash
curl -sS --noproxy '*' -o /dev/null -w 'code=%{http_code} redirect=%{redirect_url}\n' http://code.<brand>/admin/
# → code=301 redirect=http://code.<brand>/admin      ← 目录规范化会 301
```
这条对照排除「nginx 压根没配 redirect」的辩解：规则存在，**HTTP→HTTPS 的升级重定向就是没写**。

## 3) 明文提交口令，服务端真实比对（核心判据）
```http
POST http://code.<brand>/api/user/login HTTP/1.1
Host: code.<brand>
Content-Type: application/json

{"username":"zz_nosuch<rand>","password":"<随机错口令>"}
```
```
HTTP/1.1 200 OK
Server: nginx
Content-Type: application/json; charset=utf-8
Content-Length: 61
X-Shellapi-Request-Id: 2026...
Cache-Control: no-cache
（无 Strict-Transport-Security、无 Location）

{"message":"Incorrect username or password.","success":false}
```
判据链：
- 返回的是**业务失败 JSON**，不是 301、不是 400、不是 nginx 错误页 ⇒ 请求体被完整解析，口令进入了服务端比对逻辑；
- 响应头里既没有 HSTS 也没有跳转 ⇒ 浏览器/客户端在此路径上没有任何强制加密的提示；
- 同请求走 `https://` 返回**同一段 61B 文案** ⇒ 明文与密文走的是同一个处理分支，不是降级桩。

也就是说：只要有人在链路上抓包，就能直接拿到账号口令明文。

## 4) 证明明文通道 = 同一个应用实例（不是静态镜像/降级版）
```bash
curl -sS --noproxy '*' -H 'Host: code.<brand>' -o /tmp/st80.bin \
     -w 'code=%{http_code} size=%{size_download}\n' http://<ORIGIN_IP>/api/status
# → code=200 size=5250
md5sum /tmp/st80.bin     # 2955c86f357ff4fbd6ff398dc73e66c5
```
与 `https://code.<main-brand>/api/status` **逐字节相同**（含 `data.version`、`start_time`、`instanceId`）。
配套只读对照：
- `GET /api/user/self` → `401 / 158B` `AUTH_REQUIRED` ⇒ 鉴权层在明文通道上正常存在，不是被阉割的降级实例；
- `POST /api/user/epay/notify` → `200 / 4B` `fail` ⇒ 业务写面同样挂在这个实例上。

## 5) 旁路在多个 vhost 上成立
同源站 IP 加另一个 Host 直接可用：
```bash
curl -sS --noproxy '*' -H 'Host: code.<other-brand>' -o /dev/null \
     -w 'code=%{http_code} size=%{size_download}\n' http://<ORIGIN_IP>/
# → 200 / 358021，首页正文 md5 与 code.<brand> 相同
```
这个另一 vhost 在 `:443` 经 CDN 时是 502（CDN 侧回源失败），但 `:80` 直连源站完全可用 —— 典型的「CDN 侧挂了但源站还活着」的明文档口。

## 6) 无 Host 白名单
```bash
curl -sS --noproxy '*' --resolve zzother<rand>.example.com:443:<ORIGIN_IP> \
     https://zzother<rand>.example.com/api/user/self
# → 401 / 158B AUTH_REQUIRED（不是 404 / 421）
```
任意 Host 都会落到同一个应用，说明源站没有按 Host 做隔离，攻击者可以用任何自己控制的域名 + 源站 IP 构造不触发浏览器 HSTS 的明文入口。

## 7) 影响边界（为什么定 low）
- **HSTS 只在 HTML 首页响应上**（`max-age=31536000`）。浏览器一旦访问过首页，后续会强制 HTTPS；因此真实窗口是：
  1. 非浏览器客户端 / 脚本（不解析 HSTS）；
  2. 用户**首次**访问（HSTS 尚未沉淀）；
  3. `/api/*` 响应自身不带 HSTS 的中间人窗口（同一浏览器对 API 的请求是否升级，取决于此前是否已从 HTML 侧拿到 HSTS）。
- 本条**未取得会话、未取得数据**，不构成账号接管，故 low。
- 真正的高价值结论是：**CDN 边缘被完全旁路**。Cloudflare 的 WAF / 限速 / 证书层在主站上形同虚设，这解释了历史上反复出现的「CDN 侧 502 / 403，但源站直连一路 200」现象。

## 证伪条件
出现任一条即作废：
1. `http://code.<brand>/api/user/login` 返回 301/308 指向 https；
2. 明文 POST 返回的不是业务 JSON（如 nginx 4xx/5xx 页面）；
3. `code.<brand>` 的 A 记录变为 CDN 边缘 IP。

## 失败 / 误判常见原因
| 现象 | 原因 |
|---|---|
| 200 但响应头有 `Server: cloudflare` / `cf-ray` | 打到了走 CDN 的域名；换族内直连源站的那个子域 |
| 000 / TLS 握手失败 | 没加 `--noproxy '*'`，本机代理在改写 |
| 明文 POST 返回 301 | 该实例已修复（强制 HTTPS）；本条不适用 |
| 首页 200 但 `/api/*` 404 | 打到了纯静态托管，不是同一个应用实例；用 `/api/status` 的 md5 做同一性判定 |
| 看到 HSTS 就判定「已防护」 | 误判：HSTS 只在 HTML 响应上，且只对已访问过的浏览器生效；API 响应头里没有 |