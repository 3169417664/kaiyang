# cPanel `/cpanel/` 默认重定向页：匿名吐出源站真实 IP（IP 编码主机名）与面板端口

## 1 原理

托管商开启 cPanel 后，`/cpanel/`、`/webmail/`、`/whm/` 这类别名路径会落到 cpsrvd 生成的「cPanel Redirect」跳转页。
该页面为了在浏览器里补齐端口/协议，**直接把源站主机名与面板端口写进正文超链接**：

```html
<title>cPanel Redirect</title>
...
If you are not behind a firewall that blocks port 2083, you should try: preferred
https://93-123-109-207.cprapid.com:2083/
https://93-123-109-207.cprapid.com:2082/
```

如果站点在 CDN/WAF（Cloudflare 等）之后，这个页面就把 CDN **后面的真实托管面**完整交出来了：

- 源站 IP（`cprapid.com` 主机名是 IP 的破折号编码形式，`93-123-109-207` ⇒ `93.123.109.207`）；
- cPanel 面板端口（2082 明文 / 2083 TLS）；
- 顺带证明源站是 cPanel/LiteSpeed 托管（响应头 `x-turbo-charged-by: LiteSpeed`）。

## 2 前置条件

- 目标域名前端有 CDN（本例 `server: cloudflare`），业务与面板同主机或同托管商；
- 零账号、零 Cookie、零凭据；
- 必须直连：`curl --noproxy '*'`。这类域名经平台 mitm 代理常 TLS `unexpected_eof`，会得到全阴性假结论。

## 3 复现

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
D='https://<target-domain>'

# ① 主判据：一发定论
curl --noproxy '*' -m 25 -A "$UA" -D cpanel_h.txt -o cpanel.html "$D/cpanel/"
grep -oE '[0-9]{1,3}-[0-9]{1,3}-[0-9]{1,3}-[0-9]{1,3}\.cprapid\.com:20(82|83)' cpanel.html | sort -u
grep -oE '<title>[^<]*</title>' cpanel.html

# ② 同族别名一起试（命中任意一条即可）
for p in /cpanel/ /webmail/ /whm/ /cpanel; do
  curl -s --noproxy '*' -m 20 -A "$UA" -o /dev/null -w "$p %{http_code} %{size_download}\n" "$D$p"
done

# ③ 解 IP（破折号编码），仅记录，不发起连接（见 §5 边界）
python3 -c "print('93-123-109-207'.replace('-','.'))"
```

实测回显（本条目标）：

```
HTTP/2 200
content-type: text/html
server: cloudflare
x-turbo-charged-by: LiteSpeed
size=34935  title=cPanel Redirect
正文含： https://93-123-109-207.cprapid.com:2083/   https://93-123-109-207.cprapid.com:2082
```

## 4 判据与证伪

**成立**
- HTTP 200 + 正文 `<title>cPanel Redirect</title>`；
- 正文出现形如 `<a-b-c-d>.cprapid.com:2083` / `:2082` 的绝对链接（同一行还有 "If you are not behind a firewall that blocks port 2083" 这类模板文案）；
- 同一主机名的多次请求内容稳定。

**证伪/常见原因**
| 现象 | 原因 |
|---|---|
| TLS `unexpected_eof` / 000 | 走了代理。必须 `--noproxy '*'` |
| 404 / 主页 HTML | 该 vhost 未开 cPanel 别名，或 `/cpanel/` 被业务路由吃掉；换 `/webmail/`、`/whm/`、`:2083` 直连试 |
| 200 但正文无 cprapid 链接 | 面板与站点不同主机，或托管商改了模板 —— 本条不成立，别硬写 |
| 页面引用了 `cpanel.<domain>` 但 DNS 不解 | 正常：该别名常未解析（本例 `dig +short` 为空、`curl: Could not resolve host`），**不影响** IP 泄露结论 |

## 5 边界与影响（诚实口径）

- 本条只证「泄露事实」。源站 IP 与 `*.cprapid.com` 通常**不在**目标域名的授权范围内，取得 IP 后不得对其发起任何连接/端口探测，除非授权范围明确覆盖（本条实测全程未连接源站）。
- 价值在于：拿到 IP 后可判断 CDN 是否配回源白名单（若未配，则整条 CDN WAF 可被绕过 —— 但那是另一条需要单独授权验证的结论，不能由本条直接推定）。
- 面板端口 2082/2083 暴露本身也只是事实记录，不做口令尝试。

## 6 修复建议

- 关闭或限制 `/cpanel/`、`/webmail/`、`/whm/` 别名的公开访问（`/usr/local/cpanel/scripts/…` 或 vhost 层 deny）；
- 面板端口只对固定运维出口开放（防火墙白名单），不要与公网业务同主机暴露；
- 对 CDN 回源配置白名单，使源站 IP 泄露无法直接转化为绕过。

## 7 溯源

task#266 / finding_id=4146（`finding_checks.verdict=verified`、`findings.status=confirmed`）。2026-11-13 19:06 UTC，ARTEX 执行机（Linux），curl `--noproxy '*'`，零凭据。原始响应留存 `/root/artex/data/tasks/266/i148987/cpanel.html` 与 `cpanel_h.txt`。