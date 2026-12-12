# 源站 IP 暴露：SNI 直连绕过 Cloudflare 前置（证书 + 业务数据双证判真）

## 0. 判真源站的两条硬判据

单看 Server 头或 200 都不够，必须两条同时成立：

1. **证书**：`openssl s_client -servername <域名>` 取到的证书 subject=CN=<域名>、SAN 含该域、签发链正常 ⇒ 该 IP 确实为该域配置了合法证书（同名仿站拿不到）。
2. **业务数据逐条一致**：源站直连返回的 JSON 与 Cloudflare 前置返回的 JSON，商品 id 集合、offer_version 哈希逐条吻合 ⇒ 同一套业务，不是另一套同名系统。

## 1. 证书取证

```bash
printf 'GET / HTTP/1.1\r\nHost: www.buyai.dev\r\nConnection: close\r\n\r\n' > req.txt
echo | openssl s_client -connect 43.166.79.50:443 -servername www.buyai.dev 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
```

实测回显（2026-11-11 20:46 UTC）：

```
subject=CN=www.buyai.dev
issuer=C=US, O=Let's Encrypt, CN=YE2
notBefore=Oct 15 00:36:30 2026 GMT
notAfter=Jan 13 00:36:29 2027 GMT
X509v3 Subject Alternative Name: DNS:www.buyai.dev
```

## 2. 源站业务数据取证

```bash
printf 'GET /api/catalog HTTP/1.1\r\nHost: www.buyai.dev\r\nAccept: */*\r\nConnection: close\r\n\r\n' > req_cat.txt
timeout 40 openssl s_client -connect 43.166.79.50:443 -servername www.buyai.dev -quiet < req_cat.txt
```

实测回显：

```
HTTP/1.1 200 OK
Server: nginx
Content-Type: application/json; charset=utf-8
Permissions-Policy: camera=(), microphone=(), geolocation=()
Content-Security-Policy: default-src 'self'; script-src 'self' https://challenges.cloudflare.com; img-src 'self' data: https://applestoreapply.oss-cn-beijing.aliyuncs.com; form-action 'self' https://zpayz.cn https://*.zpayz.cn https://z-pay.cn https://*.z-pay.cn

{"products":[{"id":"chatgpt-plus-ios-monthly","name":"Plus iOS 月卡","price_fen":13000,...19 个商品...}],"payment_methods":["alipay"],"updated_at":"2026-11-11T20:46:34+00:00"}
```

等价的 curl 写法（跳过证书校验）：

```bash
curl -sk --noproxy '*' --resolve www.buyai.dev:443:43.166.79.50 \
     "https://www.buyai.dev/api/catalog" -o origin_catalog.json -D origin.hdr
```

## 3. 与 Cloudflare 前置逐条比对（排除仿站的关键一步）

```bash
curl -sk --noproxy '*' https://www.buyai.dev/api/catalog -o cf_catalog.json
python3 - <<'PY'
import json
a = json.load(open('origin_catalog.json'))
b = json.load(open('cf_catalog.json'))
ia = {p['id'] for p in a['products']}
ib = {p['id'] for p in b['products']}
print('origin', len(ia), 'cf', len(ib), 'identical', ia == ib)
print([p.get('offer_version', '')[:8] for p in a['products']][:8])
print([p.get('offer_version', '')[:8] for p in b['products']][:8])
PY
```

实测结果：`origin ids 19 / cf ids 19 / identical True`；offer_version 逐条吻合 `f1150722 / 97e616aa / ccf0d9d5 / 1a71b55d / b080037a …`。

## 4. 同源旁证：80 端口按 Host 头回跳正牌域名

```bash
curl -sk --noproxy '*' http://43.166.79.50/ -H 'Host: www.buyai.dev' -D -
```

实测：`HTTP/1.1 301 Moved Permanently / Server: nginx/1.28.3 (Ubuntu) / Location: https://www.buyai.dev/`。

## 5. 判据速查

| 观察 | 结论 |
|---|---|
| 证书 subject/SAN = 目标域，签发链正常 | 该 IP 为目标真实源站（仿站无法持有） |
| 源站与 CF 侧商品 id 集合、offer_version 哈希逐条一致 | 同一套业务数据，排除同名系统 |
| 响应头出现 CF 层通常会合并的重复头（如 X-Frame-Options / X-Content-Type-Options 各两次） | 说明这是 CF 之后的原始应用层输出 |
| 80 端口按 Host 头 301 到正牌域 | 进一步坐实同一站点 |
| 直连路径无 CF 的 429/挑战页 | WAF / 速率限制 / 人机校验在直连路径整体失效 |

## 6. 失败时的常见原因

- **直接用 IP 当 SNI**：源站回 `TLS alert unrecognized name` 或默认证书 → 必须 `-servername <域名>` / `curl --resolve <域名>:443:<IP>`。
- **走了本地或平台 mitm 代理**：代理自己终止 TLS，拿到的永远是代理证书或 000 → 全程 `--noproxy '*'`。
- **只看到 200 就判定同源**：必须做商品 id 集合 + version 哈希逐条比对，排除同名仿站与 CDN 回源缓存。
- **证书是泛域名/第三方证书**：需换 FOFA cert 反查或从子域解析比对另找候选，不要硬判。
- **源站有 Host 白名单**：用证书 SAN 里的其他子域做 Host 头再试。

## 7. 影响与边界

- 影响：Cloudflare 前置承载的 WAF / 速率限制 / 人机校验在直连路径整体失效；此前因 429 频控受限的建单/枚举类测试在直连路径上具备重测条件。暴露面从「边缘节点」退回「单台 nginx 后的应用本体」。
- 边界：本条目仅做归属判定与登记，未在源站直连路径发起建单、验证类请求，未做口令尝试；19 商品目录与支付渠道属公开业务数据，不构成凭据泄露。
- 修复建议：源站只允许 CF 回源 IP 段访问（防火墙/安全组 + mTLS 或 Authenticated Origin Pulls），更换不落在证书透明度日志里的源站 IP，并关闭源站 80 直连。