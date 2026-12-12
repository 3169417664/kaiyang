# 前置条件
- 目标域名前置腾讯 EdgeOne（dig 可见 CNAME → `<domain>.eo.dnse2.com` → 43.169.x.x 边缘段）
- 具备 FOFA / 证书透明等公开测绘能力（用于从证书维度反查非 CDN 段候选 IP）
- `curl` 必须 `--noproxy '*'` 直连（该域经平台 mitm 代理会 TLS EOF，curl code=000，全阴性假结论）
- 零凭据、只读 GET；端口探测只做 connect-only，不发送任何字节

## Step 1 DNS 基线：确认前缀是 CDN
```bash
dig +noall +answer fe.i6ls.com @8.8.8.8
# fe.i6ls.com. 600 IN CNAME fe.i6ls.com.eo.dnse2.com.
# fe.i6ls.com.eo.dnse2.com. 60 IN A 43.169.13.142
# fe.i6ls.com.eo.dnse2.com. 60 IN A 43.169.14.142   ← 仅暴露 EdgeOne 边缘
```

## Step 2 证书维度反查源站候选
```bash
# FOFA: cert="fe.i6ls.com"
# 命中非 CDN 段候选：81.71.88.37:443 nginx（另一候选直连 RST/connection reset，排除）
```

## Step 3 边缘基线（经 EdgeOne）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sS -k -m 20 --noproxy '*' -A "$UA" https://fe.i6ls.com/paypage/ -D base.hdr -o base.body
# HTTP/1.1 200 / 1319B / md5 d320899446d0a4214174e12fff18b16c
# 响应头含：EO-LOG-UUID: ... / EO-Cache-Status: MISS / Strict-Transport-Security
```

## Step 4 源站直连确权（核心）
```bash
curl -sS -k -m 15 --noproxy '*' -A "$UA" \
  --resolve fe.i6ls.com:443:81.71.88.37 \
  https://fe.i6ls.com/paypage/ -D c.hdr -o c.body
# HTTP/2 200 / 1319B / md5 d320899446d0a4214174e12fff18b16c（与 EdgeOne 基线逐字节相同）
# 响应头：server: nginx / set-cookie: PHPSESSID=...（PHP-FPM 动态执行，不是缓存快照）
# ★ 无任何 EO-LOG-UUID / EO-Cache-Status → 已脱离 EdgeOne 边缘

echo | openssl s_client -connect 81.71.88.37:443 -servername fe.i6ls.com 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
# subject=CN=fe.i6ls.com
# issuer=C=CN, O=TrustAsia Technologies, Inc., CN=LiteSSL RSA CA 2025
# X509v3 Subject Alternative Name: DNS:fe.i6ls.com（单域名专属证书）
```

## Step 5 端口面（纯 connect-only，每端口 1 次 connect + 8s 超时，不发送任何字节）
```python
import socket
for p in [22, 3306, 6379, 888, 8080, 5432]:
    s = socket.socket(); s.settimeout(8)
    print(p, s.connect_ex(("81.71.88.37", p))); s.close()
# 22    → 0（OPEN，elapsed 0.25s）
# 3306/6379/888/8080/5432 → EAGAIN/timeout（filtered）
```

## 判据（必须三条同时成立）
1. 源站 `/paypage/` 与 EdgeOne 基线 **md5 逐字节一致**（动态页，非静态快照）
2. 源站响应头 **不含任何 EO-***，且 `Set-Cookie: PHPSESSID` 证明应用真实执行
3. 源站出示 **该域名专属证书**（CN/SAN = 目标域名）
→ 三条齐备即坐实「直连的是源站，已绕过 EdgeOne」。

## 常见失败原因
- **走了 mitm/平台代理**：该域 TLS EOF → curl 000，全线假阴性。必须 `--noproxy '*'`。
- 直接 `https://<IP>/` 不带 SNI/Host：源站 400/421 或回默认站。必须用 `--resolve <host>:443:<ip>` 保持 SNI=域名。
- 用 `/install`（88B）当判别页：该页对任意 Host 都回同一内容，**无 vhost 判别力**；判别必须用 `/paypage/` 的 md5 + Set-Cookie。
- 若响应仍带 `EO-*`：打到的是边缘 IP，不是源站（DNS 未换 / --resolve 未生效）。
- 只信 naabu：本类目标误报多，端口面必须用 connect_ex 串行复核。

## 影响边界
- 可直接绕过 EdgeOne WAF/CC/缓存访问真实源站，后续所有验证打在无 WAF 的源站上。
- 源站 22/SSH 对公网 OPEN（CDN 后完全不可见）；3306/6379/888/8080/5432 filtered。
- 本次零凭据只读，未取得 SSH 会话、未连数据库、未读业务数据；若后续拿下主机或 DB 应升级定级。

---

# 第二轮追加：PHP 业务面的三重字节级标记（task#218 / finding_id=3175）

第一轮用 `/paypage/` 单点对齐；本轮补齐**三条不同动态端点**的字节级标记，把「同一份应用」的证据从 1 条提到 3 条，并纠正一处判活口径。

## A. 三重标记（全部零 Cookie、只读 GET、串行 3.2s）

| # | 请求（均 --resolve fe.i6ls.com:443:81.71.88.37） | 边缘侧 | 源站直连 |
|---|---|---|---|
| ① | GET /index.php | 200 / 13975B / md5 `ae59a3aa491351ed1889a3d914039504` | **同字节同 md5** |
| ② | GET /api.php?act=zzz91407&pid=1&key=0*32 | 200 / 27B / md5 `70035b51b81a59e171b50716437cc550` / `{"code":-5,"msg":"No Act!"}` | **同字节同 md5** |
| ③ | GET /getshop.php（带 X-Requested-With: XMLHttpRequest + Referer: https://fe.i6ls.com/） | 404 / 35B / md5 `797f3bcde02d20679df645d6efdbf4e2` / `{"code":404,"msg":"page not found"}` | **同字节同 md5** |

②的 27B md5 与库内 fe.i6ls.com 阴性对照记录逐字节一致 ⇒ 源站跑的是同一份自研自解析 `api.php` 源码，不是同形不同码的镜像站。

## B. 决定性信道指纹：EdgeOne 头在直连侧完全缺失
```
经 EdgeOne：HTTP/1.1 200 OK | Server: nginx | EO-LOG-UUID: 14046876377828574338 | EO-Cache-Status: MISS | Set-Cookie: PHPSESSID=...
直连源站：HTTP/2 200 | server: nginx | content-type: text/html; charset=utf-8 | vary: Accept-Encoding
           | strict-transport-security: max-age=31536000 | set-cookie: PHPSESSID=...; Max-Age=1440; path=/
           → grep -c 'eo-log-uuid|eo-cache-status' = 0
```
⇒ 直连确实绕过边缘层直达源站 PHP，不是边缘回源造成的假象。

## C. 裸 IP 默认 vhost + 证书
```
https://81.71.88.37/（无 Host 覆盖，SNI=IP）→ 200 / 13975B / md5 ae59a3aa…
裸 IP + Host: fe.i6ls.com（SNI=IP）              → 200 / 13975B / 同 md5
证书：subject=CN=fe.i6ls.com，SAN=DNS:fe.i6ls.com（单域，非 *.i6ls.com）
      issuer=TrustAsia LiteSSL RSA CA 2025，notBefore=Oct 24 2026，notAfter=Jan 22 2027
SNI=fe.i6ls.com / SNI=i6ls.com / 无 SNI 三种握手均返回同一张 fe.i6ls.com 证书
```

## D. 80 口云侧旁证
```
GET http://81.71.88.37/ 带 Host: fe.i6ls.com
→ HTTP/1.1 302，Location: https://dnspod.qcloud.com/static/webblock.html?d=fe.i6ls.com
```
腾讯云未备案拦截页 ⇒ 该主机在腾讯云，fe.i6ls.com 与该 IP 的绑定在云侧同样登记；80 口无业务直达，暴露面集中在 443。

## E. 判据纠错（重要，避免后续误判）
不带 AJAX 头的 `GET /getshop.php` 在直连侧返回 **404 / 2020B / md5 `8fe1101234f9a14f39707e58becc61fd`**，与随机路径 `/zzrand9173x.php` 的 404 逐字节同形——那是**前端/nginx catch-all 外层兜底页**，不能用于判定 .php 是否存在。必须带 `X-Requested-With: XMLHttpRequest` + 同域 `Referer` 才得到 35B 应用层判据（与 kb#28614 的两级 2020B/35B 口径一致）。

## F. 证伪条件
- 直连 IP 的 `/index.php` md5 与经 EdgeOne 的不同；
- 或直连响应中出现 `EO-LOG-UUID` / `EO-Cache-Status`；
- 或 `--resolve` 直连被拒/超时。
以上任一出现，「源站可直连绕过 CDN」不成立。本次三项均未出现。

## G. 影响（本轮增量）
- 该站 EdgeOne 上的 WAF 规则、CC 频率限制、恶意 bot 拦截、缓存与回源改写，在源站信道上一律失效；针对 fe 面的既有防护可被观测/绕过。
- fe 面全部 PHP 入口（`/api.php`、`/mapi.php`、`/submit.php`、`/api/transfer/*`、`/api/pay/submit`、`/index.php?s=` 分发、老模板与配置/备份探测）均可在该信道零 CDN 直打，判据以直连结果为准。
- 该机 80 口被腾讯云未备案拦截；本轮**未**复核 8888/宝塔面板是否开放（finding 摘要中的 8888 属于推断，复用前请自行 connect-only 复核）。