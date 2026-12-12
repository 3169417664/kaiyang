# 未强制 HTTPS + 无 HSTS：80/8080 明文提供登录 SPA、服务器公钥与全部 /svc 业务 API

## 1. 适用面
808Pay / 988Pay 同系 SPA（登录入口 `/login?id=<id>&redirect=/scanToThird`，前端 Vue3，API 走 `/svc/<base64url(GCM(path))>`，服务器公钥接口 `GET /key/v3/get`，前置 EdgeOne / Volcengine CDN 回源 Caddy / Byte-nginx）。
同系站点换域名即可复用本流程；`/svc` 客户端可直接借用库内「988Pay 前端加密 API 逆向（ECDH-HKDF+AES-GCM+HMAC）」的 node 脚本，只改 HOST 为 `http://<HOST>[:8080]`。
已知实例：808Pay（ps.dckjwang.cn，80/8080）、988Pay（p.yichuanguandao.com 与 po.yichuanguandao.com，80，同一生产构建/同一证书/同一把 P-256 公钥）。

## 2. 前置条件
- 能直连目标 80 / 8080 / 443；本机有 TUN/全局代理时 **必须 `--noproxy '*'`**，并可 `--resolve <HOST>:<PORT>:<IP>` 钉住源站。
- curl 8.x 即可；零凭据、零 Cookie；只读 GET，串行间隔 ≥1s。
- 若要用 `/svc` 打业务接口，需 node 18+（WebCrypto）或 python+cryptography 复刻 ECDH/HKDF。

## 3. 复现步骤

```bash
H=<HOST>; IP=<ORIGIN_IP>          # 例：ps.dckjwang.cn / 43.159.98.76
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36'

# [1] 80 端口：200 + text/html 且无 Location / 无 HSTS = 明文面未收敛
curl -sS --noproxy '*' -A "$UA" --resolve "$H:80:$IP" -D - -o /dev/null "http://$H/"

# [2] 8080 端口：同样完整提供应用（本实例 Server: Caddy；988Pay 实例无 8080）
curl -sS --noproxy '*' -A "$UA" --resolve "$H:8080:$IP" -D - -o /dev/null "http://$H:8080/"

# [3] 同构建判定：80/8080 与 443 首页 body 逐字节比对
curl -sS --noproxy '*' -A "$UA" --resolve "$H:80:$IP"   "http://$H/"      -o b80
curl -sS --noproxy '*' -A "$UA" --resolve "$H:8080:$IP" "http://$H:8080/" -o b8080
curl -sS --noproxy '*' -A "$UA" --resolve "$H:443:$IP"  "https://$H/"     -o b443
md5sum b80 b8080 b443; cmp -s b80 b443 && cmp -s b8080 b443 && echo "[+] 同一生产构建"

# [4] 服务器公钥在明文通道下发（客户端加密的信任根被明文承载）
curl -sS --noproxy '*' --resolve "$H:8080:$IP" "http://$H:8080/key/v3/get"
#   -> 200, 212B 左右, base64(JSON JWK: {"kty":"EC","crv":"P-256","x":"...","y":"..."})
#   与 https://$H/key/v3/get 取到的公钥一致

# [5] 443 侧也无 HSTS（浏览器永不自动升级）
curl -sS --noproxy '*' -A "$UA" --resolve "$H:443:$IP" -D - -o /dev/null "https://$H/" | grep -i strict-transport
#   无输出 = 无 HSTS；同时确认证书有效（不加 -k verify=0）

# [6] 明文口跑通加密业务 API（借用库内 988Pay 加密客户端，改 HOST）
#   node api988.js GET /api/v1/mms/home/hint/list     # 脚本内 HOST='http://<HOST>:8080'
#   -> 200 {"code":0,"msg":"操作成功","data":[{"hintCode":"add_miner_rewards", ...}]}
#   与 https://<HOST> 同名接口响应逐字相同
```

判据：**[1] 200 且无跳转 + [2] 8080 同样 200 + [3] 三端 body 一致 + [4] 明文下发公钥 + [6] 明文跑通业务 API + [5] 无 HSTS** 同时成立。

## 4. 为什么是漏洞（利用面）
- 前端"客户端加密"（ECDH P-256 → HKDF → AES-256-GCM）的安全前提是**服务器公钥可信**。公钥经 `http://.../key/v3/get` 下发、且前端在 localStorage 缓存约 24h（CACHE_KEY），on-path 验证者可替换为自持公钥：客户端用它加密登录口令 → 验证者私钥解密，得到明文口令；缓存 24h 意味着替换一次长期有效。
- `app.config.js` 为 `VITE_GLOB_API_URL:''` + `VITE_GLOB_API_URL_PREFIX:'/api'`，API 走**页面同源**；用户若通过 http 入口打开，登录凭据与后续请求整体明文。
- 认证是 Bearer token（`Authorization`）存 localStorage，明文页面可被注入脚本直接读走 ⇒ 会话劫持（无需破解 token）。
- 80/443/8080 均无 HSTS ⇒ 浏览器不会记住升级策略，首次访问与后续均可被降级；80 本身不 301，说明服务端也没做强制。

## 5. 边界（写报告时务必保留）
- **全站无 Cookie 会话**，本轮"同一 Cookie 在 8080 被接受"的设想**不成立**，不要写成 Cookie 重放。
- 需要 on-path 位置（公共 Wi-Fi、ARP 欺骗、恶意 ISP、被控网关/热点）；不等价于"匿名拿到后台权限"。
- 证书本身有效，问题在未强制 HTTPS 与公钥信任链，而非 TLS 实现缺陷。

## 6. 修复建议（供报告引用）
80/8080 全量 301 → https 并仅保留 443；443 下发 `Strict-Transport-Security: max-age=31536000; includeSubDomains; preload`；`/key/v3/get` 仅在 HTTPS 下提供并加完整性校验（如公钥指纹固定在客户端/签名分发）；token 存 HttpOnly+Secure Cookie 或至少页面侧禁止非安全上下文加载。

## 7. 同系双域名实例：988Pay p / po（80 明文 + CDN 差异绕过 UA 指纹）

target: `p.yichuanguandao.com`（前置 TencentEdgeOne）、`po.yichuanguandao.com`（前置 Volcengine CDN，`Server: Byte-nginx`）。同一条 finding 覆盖两个域名：同一生产构建、同一张证书（SAN 同时含两个域名）、同一把 P-256 公钥。

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36'

# [1] 80 明文直出，无跳转无 HSTS
curl -sS --noproxy '*' -A "$UA" -D - -o /dev/null http://po.yichuanguandao.com/
#   HTTP/1.1 200 OK | Server: Byte-nginx | Content-Length: 8060
#   无 Location / 无 Strict-Transport-Security / 无 Set-Cookie；<title>988Pay</title>

# [2] 公钥在同一明文通道下发且被 CDN 缓存（on-path 替换窗口极大）
curl -sS --noproxy '*' -A "$UA" -D - http://po.yichuanguandao.com/key/v3/get
#   HTTP/1.1 200 OK | Content-Length: 212 | Age: 26404
#   base64(JSON JWK): {"kty":"EC","crv":"P-256","x":"mQviKJ_7e9UbVG...","y":"1rUsO9eSAQ2AehwD_OSGDMsfw8WILinI9L2CHT2kKrE","alg":"ES256"}

# [3] 三端同构建（p:80 / po:80 / po:443 首页 body md5 一致，8060B）
#     证书 SAN: DNS:p.yichuanguandao.com, DNS:po.yichuanguandao.com

# [4] 明文口跑通加密业务 API（复用库内 node 加密客户端，改 APIHOST）
#     APIHOST=http://po.yichuanguandao.com node runcmp.js GET /api/v1/mms/home/hint/list
#     -> 200 {"code":0,"msg":"操作成功","data":[...]}，与 HTTPS / p 侧逐字一致

# [5] CDN 差异：p 按 UA 指纹拦、po 不拦（脚本化客户端的等价入口）
curl -sS -A 'curl/8.5.0' -o /dev/null -w '%{http_code} %{size_download}\n' https://p.yichuanguandao.com/key/v3/get
#   403 309   (server: TencentEdgeOne)
curl -sS -A 'curl/8.5.0' -o /dev/null -w '%{http_code} %{size_download}\n' https://po.yichuanguandao.com/key/v3/get
#   200 212   (server: Byte-nginx，返回 JWK)  ← WAF 指纹绕过

# [6] /svc 网关存在且强制签名：无签名头直接打 -> 500 {"msg":"Missing required headers"}
curl -sS --noproxy '*' http://po.yichuanguandao.com/svc
```

判据补充：
- `po` 与 `p` 首页 8060B、title=988Pay、body md5 相同 ⇒ 同一生产构建；证书 SAN 覆盖两者 ⇒ 同一后端。
- `po` 的 Volcengine CDN **不套用** `p` 的 EdgeOne UA 指纹策略（UA=curl/8.5.0：p=403 / po=200 且返回同一把公钥）⇒ 目标侧"必须浏览器 UA"的绕过手法不成立时，换线路域是更稳的等价入口。
- 注意：`po` 侧 `Age: 26404`，说明公钥响应被 CDN 缓存约 7.3h；on-path 替换公钥时缓存命中会降低成功率，需要按 cache key（URL/UA）触发回源再替换，或直接走 HTTP 劫持页面而非改公钥响应。
- 定级仍为 medium：需 on-path，不等于匿名接管后台。