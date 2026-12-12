# 内部 .int 命名空间泄露的可用性判定（Cloudflare 通配 DNS + 通配证书）

## 一、结论
信息面成立、利用面不成立。

- 成立：内部 zone 命名词表（环境 × 国家码）通过 CT 日志 + CF Universal SSL 通配证书 SAN 整体公开；通配 DNS 使任意随机主机名都能解析到 CF anycast。
- 不成立：全部 `.int` 主机的一切应用路径在 CF 边缘被 host 级规则硬阻断（403 `Sorry, you have been blocked`），边缘 `/cdn-cgi/image` 未开放，dev/stg 区公网 NXDOMAIN/NODATA，无历史非 CF 源站解析。未取得命令执行、会话、凭据或数据。

## 二、复核过程（2026-11-12，ARTEX worker，curl 8.18.0 / dig / openssl s_client / crt.sh / certspotter / OTX / mnemonic）

### 1. CT 泄露
```
crt.sh/?q=%.int.<brand>.com&output=json  → 296 条记录 / 17 个唯一名
certspotter                              → 33 issuances / 同一 17 个名
```
唯一名：`*.cd.int` `*.dev01.int` `*.dev02.int` `*.gh.int` `*.int` `*.ke.int` `*.mw.int` `*.ng.int` `*.stg01.int` `*.stg02.int` `*.ug.int` `*.zm.int` `int` `lite.ug.int` `sso-es.int`

### 2. 通配 DNS
```
dig +short @1.1.1.1 sso-es.int.<brand>.com          → 162.159.128.86 / 162.159.129.86
dig +short @1.1.1.1 lite.ug.int.<brand>.com         → 同上
dig +short @1.1.1.1 zzq12345abcd.cd.int.<brand>.com → 同上（随机名命中 = 通配记录）
dig +short @1.1.1.1 int.<brand>.com                 → NODATA（无 A）
```
185 个枚举名（37 名 × cd/gh/ke/ug/mw）无一例外解析到上述两个 CF IP。

### 3. dev/stg 区无公网记录
```
x1.dev01.int.<brand>.com               → NXDOMAIN
x.stg01.int.<brand>.com                → NXDOMAIN
kubernetes.default.svc.int.<brand>.com → NXDOMAIN
dev01.int / stg01.int                  → NODATA
```

### 4. 通配证书
```
openssl s_client -connect zzq12345abcd.cd.int.<brand>.com:443 \
  -servername zzq12345abcd.cd.int.<brand>.com
subject=CN=<brand>.com
issuer =C=US, O=Google Trust Services, CN=WE1
X509v3 Subject Alternative Name:
  DNS:<brand>.com, DNS:*.ng.int.<brand>.com, DNS:*.ug.int.<brand>.com,
  DNS:*.betika.com, DNS:*.zm.int.<brand>.com, DNS:*.int.<brand>.com,
  DNS:*.ke.int.<brand>.com, DNS:*.cd.int.<brand>.com,
  DNS:*.stg02.int.<brand>.com, DNS:*.stg01.int.<brand>.com,
  DNS:*.dev02.int.<brand>.com, DNS:*.gh.int.<brand>.com, DNS:*.dev01.int.<brand>.com
```

### 5. 应用层阻断
```
GET https://sso-es.int.<brand>.com/            → 403 5944B
GET https://lite.ug.int.<brand>.com/           → 403 5945B
GET https://zzq12345abcd.cd.int.<brand>.com/   → 403 5946B
HEAD/OPTIONS/PUT 任意路径                       → 403
GET https://zzq12345abcd.cd.int.<brand>.com/cdn-cgi/trace → 200 224B
  fl=... h=zzq12345abcd.cd.int.<brand>.com colo=GRU tls=TLSv1.3
  set-cookie: __cf_bm=...; Domain=<brand>.com
```
`/cdn-cgi/trace` 200 证明该 zone 接入 CF，host 级规则先于回源生效。

试过的路径（18 个真名 + 随机名，全部 403）：`/`、`/realms/master/.well-known/openid-configuration`、`/auth/realms/*`、`/oauth2/*`、`/saml/metadata`、`/login`、`/admin`、`/actuator/health`、`/swagger-ui.html`、`/v3/api-docs`、`/.env`、`/robots.txt`。

### 6. 边缘代理/SSRF 尝试（全部失败）
```
GET /cdn-cgi/image/width=64/https://<正常业务域>/favicon.ico        → 403 4832B
GET /cdn-cgi/image/width=64/https://example.com/                    → 403 4832B
GET /cdn-cgi/image/width=64/http://169.254.169.254/latest/meta-data/→ 403
```
Cloudflare Image Resizing 在该 zone 未开放。

### 7. 旁路排除
多 UA / HTTP1.1-2 / 浏览器头+`__cf_bm` / HTTPS 8443·2053·2083·2087·2096 / HTTP 8080·2052·2082·2086·2095·8880 / Host 大小写与结尾点 / SNI-Host 错配 → 全 403；多 colo（ARU/SCL/CDG/CWB/POA/BOM/MIA/GRU/GIG/FOR）一致。
阳性对照（同出口同 UA）：`test.<brand>.com/en-ke/` → 200（5125B）、`ke.<brand>.com` → 301、`/cdn-cgi/trace` → 200。
→ 属 host 级 WAF 硬阻断，非 Bot Management 挑战、非出口被封。

被动 DNS：OTX 只有 `lite.ug.int` 的 CF IP（2025-09-18），mnemonic 三主机 count=0，无历史非 CF 解析，无源站直连旁路。

## 三、可利用性判定
| 判据 | 结果 |
|---|---|
| 暴露非 CF 源站 IP | 否 |
| 匿名可达的 SSO/staging 应用 | 否 |
| 证书通配 host 当代理/SSRF 跳板 | 否 |
| 换取凭据/会话/命令执行 | 否 |
| 实际价值 | 内部 zone 命名披露，情报层 |

## 四、加固措施
1. 内部 zone 的 DNS 记录移出公网 Cloudflare zone，拆内网专用权威 DNS。
2. 证书签发只覆盖当前对外主机名，取消内部通配 SAN 的公开签发；对已签发证书做 CT 监控告警。
3. 内部命名改不可猜测体系，公网侧不出现 `int`/`dev`/`stg` 语义标签。
4. 保留 `.int` 主机的 CF host 级阻断规则作兜底，对边缘 `/cdn-cgi/*` 路径做统一策略审计。