# ai-airdrop.com 源站真实 IP 暴露（Cloudflare 可完全绕过）

## 一句话

Cloudflare 前置的 ai-airdrop.com 可用证书反查定位源站 `43.129.171.68`；直连该 IP 并设置 `Host` 头即命中同一份业务代码（含 pay 子站），响应头无 `cf-ray` / `cf-cache-status`，说明打的是源站本体而非 CF 边缘。任何依赖 CF WAF / 限速 / 隐藏 IP 的防护对本路径完全失效。

## 前置条件

- 可出网；建议使用可轮换的出口（源站对单一出口有 fail2ban 全端口封禁史，本次首轮即遇到，换出口后恢复）。
- 零凭据。
- curl 必须 `--noproxy '*'` 直连；走本机/平台代理会打到 CF 边缘或得到改写响应，是最常见假阴性来源。
- 证书反查需要 FOFA/Shodan 等空间测绘权限；无权限时可改用 crt.sh + 子域枚举 + 逐个解析比对（解析到 CF 段的是边缘，解析到自有网段的是源站）。

## 复现步骤

### 1) 证书反查定位候选源站

```text
FOFA: cert="ai-airdrop.com"
→ https://43.129.171.68:443  Server: nginx  title=ChatGPT Plus / Pro 充值与兑换凭证...
```

判据：返回 IP 不属于 Cloudflare 段（104.x / 172.67.x / 188.114.x），且 `Server` 不是 `cloudflare`、响应头无 `cf-ray`。

### 2) Host 头亲和验证（3 发）

```bash
IP=43.129.171.68
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sk --noproxy '*' -A "$UA" -H 'Host: ai-airdrop.com' \
  -o a.html -w '%{http_code} %{size_download}\n' https://$IP/
# 200 177042（主站首页）

curl -sk --noproxy '*' -A "$UA" -H 'Host: pay.ai-airdrop.com' \
  -o b.html -w '%{http_code} %{size_download}\n' https://$IP/
# 200 9560（Airdrop Shop Pay，Set-Cookie: PHPSESSID=...）
```

判据：同一 IP 按 Host 分流多个业务 vhost，且响应头无 `cf-ray` / `cf-cache-status` / `server: cloudflare`。补充观察：Host 为空 / localhost / 127.0.0.1 / `_` 时返回 `default_server`（本例即主站 200/17426），说明源站未做 Host 白名单；某个未在本机托管的子域返回 404。

### 3) 证书终验（排除蜜罐 / 镜像 / CF 通用证书）

```bash
openssl s_client -connect 43.129.171.68:443 -servername ai-airdrop.com </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
# subject=CN=ai-airdrop.com
# issuer=C=US, O=Let's Encrypt, CN=YR2
# SAN: DNS:ai-airdrop.com, DNS:www.ai-airdrop.com
```

判据：源站持有该域名的真证书（SAN 精确含目标域），有效期覆盖当前，而非 Cloudflare 通用证书。

### 4) 同源终验（逐标签 diff，排除镜像站 / 缓存陈旧）

```bash
curl -sk --noproxy '*' -H 'Host: pay.ai-airdrop.com' https://43.129.171.68/ > A_origin.html
curl -sk --noproxy '*' https://pay.ai-airdrop.com/ > B_cf.html
diff <(sed 's/></>\n</g' A_origin.html) <(sed 's/></>\n</g' B_cf.html)
```

实测差异仅 4 行且全部为 CF 注入：

```text
322c322
< </i> 邮箱：<a href="mailto:">
---
> </i> 邮箱：<a href="/cdn-cgi/l/email-protection#37">
336a337,338
> <script data-cfasync="false" src="/cdn-cgi/scripts/5c5dd728/cloudflare-static/email-decode.min.js"></script>
```

判据：业务标记计数一致（本例 `'Airdrop Shop Pay'` origin=6 / cf=6），体积差 9691-9560=131B 恰等于注入字节量 ⇒ 同一份代码，非镜像。

### 5) 端口面（只报告实际 OPEN）

```text
22/tcp   OPEN  SSH-2.0-OpenSSH_8.9p1 Ubuntu-3ubuntu0.18
80/tcp   OPEN  Host: pay → 301 Location: https://pay.ai-airdrop.com/
443/tcp  OPEN  200/9560B，Set-Cookie: PHPSESSID
21/3306/6379/27017/888/8888/8080/8443/9000/9001/9090/9200/5432/1433/2222 等：filtered
```

## 判据汇总

| 观察 | 结论 |
|---|---|
| 200 + 无 cf-ray / cf-cache-status | 打到源站本体，不是 CF 边缘 |
| 换 Host 头返回不同业务 | 源站按 vhost 承载多业务，绕过面扩大 |
| SAN 含目标域的真证书 | 排除 CF 通用证书 / 蜜罐镜像 |
| 逐标签 diff 仅 CF 注入差异 | 同一份代码，确认同源 |
| 换出口后仍 200/同体积 | 源站长期存活，非瞬时 |

## 常见失败原因

1. 走代理或未 `--noproxy '*'`：拿到 CF 边缘 / 代理改写页 → 全阴性假结论。
2. 出口 IP 被源站 fail2ban 全端口封禁：换出口再试（本案首次即遇）。
3. 只试 `https://<IP>/` 不带 Host：nginx `default_server` 可能返回别的站点，误判「不是目标」。
4. 只看主站不看子域：不同 Host 对应不同业务（主站 177KB vs pay 9.5KB）。
5. FOFA 结果里混入 Cloudflare 边缘 IP：先按 ASN/段过滤，再逐个做 Host 亲和验证。
6. 用 HTTPS 直连但未带 SNI：部分 nginx 会落到默认 vhost；curl 用 `--resolve` 或 `-H Host` 并确认证书。

## 影响与边界

- 已证明：源站 IP 暴露、Host 头可命中同源业务、源站持有真证书、与 CF 后站点为同一份代码；CF WAF / 限速 / 地域策略对直连路径失效。
- 未证明：后台管理权限、服务器权限、数据库权限、兑换凭证；本条仅为信息暴露面，不能直接等同上述四向目标达成。
- 后续所有针对该目标的请求都应固定 `--resolve <域名>:443:<源站IP>` 或 `-H 'Host: <域名>' https://<IP>/`，以绕开 CF 频控与封禁。