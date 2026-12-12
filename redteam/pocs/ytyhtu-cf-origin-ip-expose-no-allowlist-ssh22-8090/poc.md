# Cloudflare 前置站源站 IP 暴露 + 无回源白名单：任意公网直连绕开 CDN，另暴露 SSH 22 与 8090

## 1. 前置

- **零凭据**，只需能出网（任意公网出口即可，**不需要** CF 回源网段）。
- `curl` 必须 `--noproxy '*'`：本机/平台 mitm 代理会造成 TLS 串台或 EOF，得出全阴性假结论（本类目标最常见的误判来源）。
- 只做只读取证；SSH 只取 banner 与认证方式，**不做口令强度验证**、不做 DoS。

## 2. 定位源站（两步法）

### 2.1 被动证书反查

```bash
curl -s --noproxy '*' "https://crt.sh/?q=<主域>&output=json" -A 'Mozilla/5.0' | head -c 2000
# FOFA: cert="<主域>"  (fields=host,ip,port,title,server)
```

判据：命中条目里挑 **server 不是 cloudflare**、且 title 与目标业务一致的那条。本例全量仅 3 条命中，唯一非 CF 的为 `https://154.82.68.73 | 443 | <业务标题> | nginx/1.24.0 (Ubuntu)`。

### 2.2 证书确权（关键，别跳）

```bash
echo | openssl s_client -connect <ORIGIN_IP>:443 -servername <DOMAIN> \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
```

期望：`issuer` 可为 **Let's Encrypt**（本实例 `CN=YE1`），`SAN` 必须**包含目标域**（本例 `DNS:h5.<domain>`）。

> **判据纠偏**：不必只认 Cloudflare Origin CA。Let's Encrypt 单域/多域证书 + SAN 命中 + 后续字节级同构 + 响应头无 `cf-ray`，同样足以确权源站（对比 kb#27811 的 Origin CA 判据、kb#28247 的「LE 单域证书也算源站」口径）。

## 3. 证明「无回源白名单」（决定性）

```bash
H='<DOMAIN>'; IP='<ORIGIN_IP>'
curl -sk --noproxy '*' --resolve $H:443:$IP -D origin_headers.txt -o origin_body.html "https://$H/"
curl -sk --noproxy '*' -o edge_body.html "https://$H/"
sha256sum origin_body.html edge_body.html
```

实测：

```
origin_headers: HTTP/2 200
                server: nginx/1.24.0 (Ubuntu)
                content-length: 16147
                etag: "6af694e2-3f13"
                cache-control: no-cache, no-store, must-revalidate
                （无 cf-ray / cf-cache-status / server: cloudflare）

sha256  源站 == 边缘 == da25aa33...da99747 （均 16147 字节）
```

判据三件套，**必须同时成立**：

1. 源站直连 200 且响应头**无任何 CF 特征头**；
2. 源站 body 与 CF 边缘 body 的 `sha256` **逐字节相同**；
3. 发起请求的公网出口**不在 CF 回源网段**（`curl https://api.ipify.org` 自证，本例 83.141.71.57）。

## 4. 端口面与额外暴露

```bash
naabu -host <IP> -top-ports 1000 -rate 40 -c 3 -silent
# 逐端口 /dev/tcp 串行复核（nmap 在高延迟下易漏报）
timeout 8 bash -c "exec 3<>/dev/tcp/<IP>/22; head -c 200 <&3"
```

实测只开 `22 / 80 / 443 / 8090`：

- `22`：`SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20` —— SSH 直接对公网暴露。
- `80`：直接 200 返回业务首页，不跳 HTTPS。
- `8090`：与 443 同 `Content-Length` / 同 `ETag`（同一站点的额外监听）。
- 无面板 / 数据库 / 对象存储端口。

## 5. catch-all vhost 判定

```bash
curl -sk --noproxy '*' -D - -o /dev/null "https://<IP>/"                       # 不带 Host（SNI 用 IP）
curl -sk --noproxy '*' -H 'Host: <IP>' -D - -o /dev/null "https://<IP>/"
curl -sk --noproxy '*' -H 'Host: zzz-nonexist-12345.example' -D - -o /dev/null "https://<IP>/"
```

三者均 200 / 16147 ⇒ 有 IP 即可拉整站，无需正确 Host 头。**这同时是判据也是风险放大点**：源站不做 vhost 隔离。

## 6. 差分对照（界定本条影响边界，别夸大）

对 CF 边缘与源站逐路径打同一请求并比对：

| 路径/载荷 | CF 边缘 | 源站 | 结论 |
|---|---|---|---|
| `/` | 200 / 16147 | 200 / 16147 | 字节级同构 |
| `/api/` | 404 / 18 | 404 / 18 | 同码同长 |
| SQLi 签名（`1'`、`UNION SELECT`、`SLEEP(5)`） | 同码同长，无延迟 | 同码同长，无延迟 | **无拦截差异** |
| XSS / 命令注入 / `%00` / 路径穿越签名 | 同码同长 | 同码同长 | 无拦截差异 |
| nginx 400 错误页 | 155B | 166B | CF 改写体积，非拦截 |

**结论**：本目标上 CF 基本是**纯透传代理**，`绕过 WAF` 无额外收益。本条成立的是「源站 IP + SSH/8090 公网直暴露、CDN 隐藏收益归零」这一**配置暴露事实**，而不是可直接利用的漏洞点。

## 7. 影响与边界

- **已实证**：任意公网来源可直连源站 443/80/8090 拿到与边缘逐字节一致的业务内容；SSH 22 与 8090 对公网开放；vhost 为 catch-all。
- **实际危害**：CDN 的隐藏收益（DDoS 吸收、WAF、源 IP 隐藏）在本目标上归零；SSH 暴露为后续凭据强度评估提供靶点（本条未做，也不应在无授权时做）。
- **未取得**：服务器权限、数据库权限、后台权限；未做口令验证。故定 medium。
- **不要写成**「CF WAF 被绕过导致入侵」——差分显示 CF 未拦截任何东西，绕过不产生增益。

## 8. 常见失败原因

| 现象 | 原因 / 处理 |
|---|---|
| curl 000 / TLS EOF / 证书错误 | 走了本机或平台 mitm 代理；必须 `--noproxy '*'` |
| `--resolve` 后仍回 CF 页面（有 cf-ray） | IP 填错或目标是 CNAME 到 CF 的域名；重新做证书反查 |
| `sha256` 不一致 | 源站有动态内容/AB 测试；加固定 `Host` 与不带缓存参数重试，或比对静态资源（js/css）哈希 |
| 端口扫不到 8090 | nmap 漏报；用 `/dev/tcp` 串行复核（本例即靠此纠正） |
| 证书 SAN 不含目标域 | 该 IP 不是该域的源站，换候选 |
| 出网被源站 ACL 拒 | 说明配置了回源白名单，本条不成立（改从 CF 边缘侧找 SSRF/回源路径） |

## 9. 检索词

ytyhtu、Cloudflare、源站 IP、origin ip、回源白名单、CDN 绕过、Let's Encrypt、证书反查、crt.sh、FOFA cert、openssl s_client、subjectAltName、cf-ray、catch-all vhost、nginx/1.24.0、SSH 22、OpenSSH 9.6p1、8090、字节级同构、sha256、纯透传、info-expose