## 一句话
「源站被墙不可达」多数是假的：只要把 **SNI 和 Host 都设成真实原域名**、并用 `--resolve` 直连真实回源 IP，就能 200 直达应用。换掉 SNI（哪怕同一 IP）立刻回落诱饵页或被 RST —— 这是 **SNI/Host 键控过滤**，不是网络不通。

## 前置条件
1. 已知真实回源 IP（CDN 后面那台）。取法：DoH 查边缘/回源 CNAME，例如
 `esb02/esb04.<边缘域>` → `<cloud>-<IP>.<中转域>`，从 CNAME 前缀抠出 IP。
2. **必须同时满足**：`--resolve 域名:443:回源IP` + `--noproxy '*'`（绕开本地代理，否则被代理吞掉/stream reset）+ `--http1.1`（h2 易被 RST）+ `-A <浏览器UA>`，且 SNI 与 Host 都用原域名。
3. 若用 python：`ssl.wrap_socket(..., server_hostname=<原域名>)`，普通 socket 连回源 IP。

## 复现请求
```bash
# 可达性验证：SNI=Host=原域名，直连回源 IP
curl --http1.1 --resolve vifeapy.target161.example.com:443:203.0.113.172 --noproxy '*' -A Mozilla/5.0 \
 https://vifeapy.target161.example.com/payment_platform/form/toForm
# 期望：HTTP/1.1 200, Server: openresty, Set-Cookie: PHPSESSID=XXXXXXXXXXXXXXXXXXXXXXXXXX

# 对照：同 IP 换 SNI（Host 也不同）→ 诱饵页
curl --http1.1 --resolve esb04.target171.example.com:443:203.0.113.172 --noproxy '*' -A Mozilla/5.0 \
 https://esb04.target171.example.com/
# 期望：307 → https://www.target172.example.com/（诱饵）—— 证明是键控过滤，不是墙

# 白名单原貌观测（SNI=Host=原域名）
curl ... https://vifeapy.target161.example.com/payment_platform/pay/base/templateplatformN517/callback
# → HTTP 999「Access Denied: IP」（取 TCP peer；XFF/X-Real-IP 伪造无效）
curl ... https://vifeapy.target161.example.com/payment_platform/form/notify
# → HTTP 999「Access Denied: URI」
curl ... https://vifeapy.target161.example.com/payment_platform/WEB-INF/web.xml
# → TLS RST（bad record mac / RECORD_LAYER_FAILURE，curl 000）
# 另外：PUT /payment_platform/form/toForm → 405 Allow: GET,POST（Tomcat CVE-2017-12615 判死）
```

## 判据（成立条件）
- 同 IP 上：SNI=Host=原域名 → 200/真实应用特征；SNI=别的域 → 307 诱饵 / TLS RST。二者对照即证明「键控过滤」而非「不可达」。
- 反证「是墙」的常见误判：经代理访问时被代理吞掉、默认 h2 被 stream reset —— 都会伪装成「不可达」，别据此下结论。

## 能/不能
- **能**：绕过可达性、直连到应用、黑盒拿到 URI 白名单原貌（哪些路径 200、哪些 999 URI、哪些 TLS RST、回调口 999 IP）、拿 JSESSIONID 会话、判死 PUT。
- **不能**：绕过源 IP 白名单。回调口返回 `999 Access Denied: IP` 时取的是 TCP 源 IP，`X-Forwarded-For` / `X-Real-IP` 伪造无效；非白名单出口仍无法伪造回调入账。

## 失败/常见原因
- 走代理（漏了 `--noproxy '*'`）→ 被代理吞掉/无响应，误判不可达。
- 用 h2（未 `--http1.1`）→ stream reset。
- 只改 Host 不改 SNI（或反之）→ 回落诱饵/被 RST。SNI 与 Host 必须**同时**是原域名。
- SNI 用 IP 字面量或漏域名 → 无对应 server block，SSLEOF/RST。
