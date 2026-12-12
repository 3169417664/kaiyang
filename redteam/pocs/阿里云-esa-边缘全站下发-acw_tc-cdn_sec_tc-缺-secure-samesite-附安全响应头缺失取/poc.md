# 阿里云 ESA 边缘 Cookie 安全属性缺失取证（acw_tc / cdn_sec_tc）

## 现象（原始报文）

GET /api/v1/healthz HTTP/1.1
Host: yjs.kgxbba.com
User-Agent: <ARTEX_UA>
Accept: */*

HTTP/1.1 200 OK
Server: ESA
Content-Type: text/plain; charset=utf-8
Content-Length: 2
Set-Cookie: acw_tc=<VALUE>;path=/;HttpOnly;Max-Age=3600
Set-Cookie: cdn_sec_tc=<VALUE>;path=/;HttpOnly;Max-Age=3600
via: ens-cache22.l2hk12[9,0,DP], ens-cache27.l2jp2[60,0,DP], ...
x-site-cache-status: DYNAMIC
EagleId: <VALUE>

GET / HTTP/1.1
Host: yjs.kgxbba.com

HTTP/1.1 200 OK
Server: ESA
Content-Type: text/html; charset=utf-8
Set-Cookie: acw_tc=<VALUE>;path=/;HttpOnly;Max-Age=3600
Set-Cookie: cdn_sec_tc=<VALUE>;path=/;HttpOnly;Max-Age=3600
cache-control: no-store, no-cache, must-revalidate, proxy-revalidate, max-age=0
Vary: Accept-Encoding
(无 Strict-Transport-Security / Content-Security-Policy / X-Frame-Options / Referrer-Policy)

## 判据

1. 200 响应中同时出现 acw_tc 与 cdn_sec_tc 两条 Set-Cookie（任意匿名路径，说明是边缘统一下发而非业务代码）。
2. 属性串仅 path=/;HttpOnly;Max-Age=3600 —— 缺 Secure、缺 SameSite。
3. 同类安全响应头（HSTS/CSP/XFO/Referrer-Policy）全站缺失，佐证是配置面问题而非单路径疏漏。

## 复核命令

    curl -sS -D - -o /dev/null --noproxy '*' https://<TARGET>/api/v1/healthz
    curl -sS -D - -o /dev/null --noproxy '*' https://<TARGET>/

批量判据（只看 Cookie 属性）：

    curl -sS -D - -o /dev/null --noproxy '*' https://<TARGET>/ | grep -i '^set-cookie'
    # 期望看到 ...;path=/;HttpOnly;Max-Age=3600，且整串不含 Secure / SameSite

## 定级与影响边界

- acw_tc / cdn_sec_tc 是阿里云 ESA / 风控反爬令牌，不是业务会话；业务鉴权走 Authorization: Bearer 时，泄漏该 Cookie 不足以接管账号 → low。
- 若目标把该 Cookie 当会话或参与鉴权（少见），才考虑升级。
- 缺 HSTS 的独立价值是：明文 80/HTTP 与降级劫持面（另见 SSL-strip 判定条目）。

## 失败排查

- 520/403：换出口（直连边缘 / 平台代理互为对照），并把两边结果都记下来。
- 多个边缘 IP 结果不一致：逐个 --resolve 复验，按最差节点定性但注明差异。
- Cookie 已带 Secure/SameSite：该租户已开启策略，本条不适用，不要硬报。