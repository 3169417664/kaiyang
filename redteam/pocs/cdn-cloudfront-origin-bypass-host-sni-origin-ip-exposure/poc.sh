# CDN 前置站源站直连暴露（CloudFront 型）—— 定位 / 验证 / 边界

> 适用：目标站 DNS 指向 CloudFront / 其他边缘 CDN，边缘有 WAF、人机挑战、限速、地域封禁，
> 需要一条不经边缘的通路做后续探测与凭据强度验证。

## 一、前置与判据总览

成立需同时满足三条（缺一就可能只是 CDN 节点回落）：

1. 伪造 Host/SNI 直连候选 IP，返回的 body 与经 CDN 取到的**逐字节一致**（md5 相同）；
2. 该 IP 出示的是**源站自有证书**（Let's Encrypt / 自签 / 内部 CA），
   而 CloudFront 边缘一律用 Amazon 签发证书——证书签发者是区分"源站"与"边缘"最硬的证据；
3. 80 端口用同样 Host 直连也返回整站且**无 301 跳 HTTPS**（说明 HTTPS 强制只在边缘做）。

## 二、找源站 IP（按命中率排序）

```bash
# 0) 先确认外层真的是 CloudFront
dig +short CNAME www.<target>          # 例: dhn6190dw6kjc.cloudfront.net
curl -sI https://www.<target>/ | grep -iE 'via|x-cache|server'   # Via: 1.1 ...cloudfront.net

# 1) 同主体姊妹域 apex A 记录（最省事：白标/多品牌站常把真源站暴露在姊妹域上）
for d in <target> <sister-domain-1> <sister-domain-2>; do
  echo "== $d"; dig +short A $d @1.1.1.1; dig +short A $d @8.8.8.8
done
# 实测：A 记录给出 6 台非 CDN IP（同一 ASN，如 23.147.76.2/3/4、23.145.196.2/3/4）

# 2) 证书/CT 反查：crt.sh、rapiddns、Netcraft 按 organization / SAN 反查同主体其他域
# 3) 前端 bundle / config 里的 apiBase、wsUrl、static 域常直接写内部域名或 IP
```

排除 CDN 节点：看 IP 归属（CloudFront 段为 AWS 边缘段）与响应头是否仍带 `via: ...cloudfront.net`。

## 三、验证（三条判据的完整命令）

```bash
H='www.<target>'; IP='<origin-ip>'

# 1) 基线：经 CDN
curl -sS --noproxy '*' https://$H/ -o /tmp/cdn.html -w '%{http_code} %{size_download}\n'
md5sum /tmp/cdn.html

# 2) 直连源站：伪造 Host + SNI（--resolve 同时改 DNS 与 SNI）
curl -skS --noproxy '*' --resolve $H:443:$IP https://$H/ -H "Host: $H" \
     -o /tmp/origin.html -w '%{http_code} %{size_download}\n'
md5sum /tmp/origin.html          # 必须与 cdn.html 一致

# 3) 证书归属：源站是自有证书，边缘是 Amazon
openssl s_client -connect $IP:443 -servername $H </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -ext subjectAltName
# 实测源站: subject=CN=www.<target>; issuer=Let's Encrypt YR2;
#           SAN = DNS:<apex>, DNS:www.<target>

# 4) 明文 80 端口面（绕过边缘的强制 HTTPS）
curl -sS --noproxy '*' -H "Host: $H" http://$IP/ -o /tmp/plain.html \
     -w '%{http_code} %{size_download} redirect=%{redirect_url}\n'
# 200 + 无 Location = 80 端口明文整站直出

# 5) 源站额外服务面（naabu/masscan；注意限速）
naabu -host $IP -top-ports 100 -rate 150
# 实测: 22,80,81,443,8443；22 = SSH-2.0-OpenSSH_8.7
```

## 四、判据对照表

| 观察 | 含义 |
|---|---|
| body md5 与 CDN 一致 | 同一份应用产物，非占位页/默认站 |
| 证书 issuer = Let's Encrypt/自签 | 源站本体；issuer = Amazon = 还在 CloudFront |
| 80 返回 200 且无 Location | 边缘之外的明文入口存在 |
| `--noproxy '*'` 后仍 200，而走代理时响应头出现 `via: cloudfront` | 确认代理会按 SNI 分流，直连与边缘是两条链路 |
| Host 换成无关域 → 默认站/404 | 源站走 vhost 路由（说明拿到的确实是业务 vhost，而非泛解析） |

## 五、直连之后能干什么 / 不能干什么

- **能**：无挑战、无边缘限速地复用所有已验证结论——登录接口凭据强度验证、API 未授权探测、
  文档面测绘（`/v3/api-docs`、`doc.html`、`actuator/health` 在源站直接可达）。
- **不能**：绕过边缘 ≠ 绕过应用授权。源站仍有应用层过滤器（如 `/admin/` 前缀统一拦截返回
  `{"code":-1,"msg":"ILLEGAL_REQUEST"}`）；也不等于绕过登录态校验。
- **限速仍在**：直连单 IP 密集请求约 40~50 次后源站开始超时（源站侧突发限速），
  此时边缘反而正常——说明限速点已从边缘移到源站，需要换节点或降速。

## 六、常见失败原因

1. 没有 `--noproxy '*'`：本机/平台代理按 SNI 分流回边缘，得到"直连成功"的假象
   （响应头会出现 `via: ...cloudfront.net`）。
2. `--resolve` 的域名与 `Host` 头不一致 → 落到默认 vhost（常见 404 / 548B 默认页）。
3. 开了证书校验 → `certificate verify failed`（源站证书常不含 IP SAN）。
4. 只打 443：源站另开 80/81/8443，80 明文面往往就是最强的旁路。
5. 目标已上回源 secret header 或源站 IP 白名单 → 直连返回 403 / 握手失败，本条不成立。
6. 证书 issuer 仍是 Amazon → 打到的还是 CloudFront 边缘，源站 IP 未找对。

## 七、同族观察（记录，勿当成本条主结论）

直连源站同时确认该微服务文档面带匿名暴露：`/futures/fapi/market/v3/api-docs`
（200 / 67540B / openapi=3.0.3 / 49 paths）、`/v2/api-docs`、knife4j `doc.html`、
`actuator/health`（`{"status":"UP"}`），无需任何认证头。**注意当前构建的 49 条路径中 0 条 `/admin/`**，
后台路由已从文档中移除，影响降为暴露面测绘（low）。
文档泄露本身的完整打法与历史 205 条含 admin 路由的记录见知识库条目
`mgbx-whitelabel-springdoc-admin-feign-205-endpoints-unauth`。