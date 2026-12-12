# title-only SSRF 判定与绕过矩阵

## 适用场景
SSRF 接口只返回 `<title>` 或统一错误码（如 `{"code":-19,"message":"crawl title failed"}`），无法直接看到响应体。需要快速判断「内网到底通不通」以及「值不值得继续打」。

## 核心判据：失败耗时两档
同一 keep-alive 会话（避免 TLS 冷启动噪声），失败耗时通常只有两档：

| 现象 | 耗时 | 含义 |
|---|---|---|
| 本地拒绝 | **0.30–0.45s** | 应用层 IP 黑名单 / URL 校验直接拒绝（TCP 未发出） |
| 真实丢包 | **2.80–3.60s** | 真的发了 SYN，对端/链路上丢包（典型 connect timeout） |
| DNS 失败 | ~0.35s | 与本地拒绝同档，需结合 IP 直连对照区分 |
| 正常抓取 | 0.4–2.5s | 返回 code=0 与 title |

**基线**：先请求公网「明确开放 80/443」的主机确认正常，再请求公网「关闭端口」（如 `http://1.1.1.1:81/`、`http://9.9.9.9:81/`）拿到 3s 级丢包基线，然后才测私网。若私网与公网关闭端口耗时相同（3s+），说明包真的发出去了；若私网明显更快（0.4s），说明是本地校验拦的。

## 绕过矩阵（按顺序测，每类 2 次取稳定值）
1. **IP 表示法**：十进制 `167772161`、十六进制 `0x0a000001`、八进制 `012.0.0.1` / `017700000001`、尾点 `10.0.0.1.`、短写 `127.1`、IPv6 映射 `[::ffff:10.0.0.1]`、userinfo `http://1.1.1.1@10.0.0.1/`、`0.0.0.0`。
2. **DNS 指向私网**：`<ip>.traefik.me`、`<ip>.sslip.io`、`<ip>.nip.io`、`localtest.me`、`lvh.me`。先用 DoH 确认真实解析（`https://cloudflare-dns.com/dns-query?name=...&type=A`，本机 DNS 可能被劫持不可信）。判定：若公网 IP 域名（如 `1.1.1.1.traefik.me:81`）走 3s 档、而私网 IP 域名走 0.4s 档，则 guard 是「解析后再判 IP」，域名绕过不成立。
3. **302 逐跳**：用 `https://postman-echo.com/redirect-to?url=<enc>` 跳转到私网/域名/编码形式，同时用跳转到 Bing 做阳性对照（能回 `xxx - Bing` 说明跳转被跟随）。若跳转私网仍 0.4s，说明每跳都复检。
4. **协议 scheme**：`file://`、`gopher://`、`dict://`、`ldap://`。注意 WAF 会对 `url` 参数做解码深检：`gopher%3A%2F%2F` 和内嵌在 redirect 参数里的 `gopher://` 都可能 566；`file://` 可能被网关 439。
5. **JS 渲染判定**：`<title>BEFORE</title><script>document.title='AFTERJS'</script>` 经 httpbin base64 提供，回 `BEFORE` = 静态解析，无浏览器。

## 结论口径
- 私网/环回/元数据全部 0.4s 档：无内网访问，SSRF 上限 = 公网抓取 + DNS OOB，无法读数据、无法落 shell。
- 169.254/100.64 走 3s 档：会发真实 TCP 但被丢包，说明 guard 未覆盖 link-local/CGNAT，但链路仍不可达。
- 只有出现「私网/元数据 URL 返回 code=0 且非空 title」或 gopher/dict 成功，才算可利用。

## 坑
- 本机 DNS 可能被环境劫持（返回 198.18.x.x），必须用 DoH 校验解析结果。
- 冷启动首包比 keep-alive 慢 0.3-0.5s，单次测量容易误判，每个目标至少两次。
- 公网不可达端口若被防火墙直接 REJECT 会很快，选 Cloudflare/DNS 大厂 IP 的关闭端口更接近「丢包超时」基线。
- 只回 title 的接口不要指望读 JSON/纯文本响应，非 HTML 一律失败。