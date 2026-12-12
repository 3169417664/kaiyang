# ASUSWRT 路由器管理面公网裸暴露 + 同主机群晖 WebDAV 身份互证

## 前置条件
- 8443/tcp（或改端口后的管理口）对公网可达
- 零凭据；curl 必须 `--noproxy '*'` 直连

## 复现步骤

### 1) 确认是 ASUSWRT 管理面，而非群晖 DSM
```bash
curl -sS --noproxy '*' -D - "https://<IP>:8443/" -o root.html
```
期望：
```
HTTP/1.0 200 OK
Server: httpd/3.0
x-frame-options: SAMEORIGIN
Content-Type: text/html

<HTML><HEAD><script>window.top.location.href='/Main_Login.asp';</script></HEAD></HTML>
```
关键判据：`Server: httpd/3.0` + JS 跳转 `/Main_Login.asp`（群晖 DSM 用 nginx，路径为 `/webman/...`）。

### 2) 取确切型号（主判据）
```bash
curl -sS --noproxy '*' -o login.html "https://<IP>:8443/Main_Login.asp"
grep -o 'prod_madelName">[^<]*' login.html
```
本例：200、22178B、`<title>ASUS Login</title>`、页面内 `prod_madelName">RT-AX58U`。

### 3) 证明外部任意来源可访问（不是仅内网可见）
```bash
curl -sS --noproxy '*' "https://<IP>:8443/Nologin.asp"
```
本例 200、1245B，页内 `login_ip_str_now()` 返回服务端记录的访问者公网 IP → 登录页确实对外服务且回显客户端来源。

### 4) 同主机旁证：群晖 WebDAV 身份确认
```bash
curl -sS --noproxy '*' -D - "https://<IP>:5006/" -o /dev/null
echo | openssl s_client -connect <IP>:5006 -servername <hostname> 2>/dev/null | openssl x509 -noout -subject -issuer -dates
```
期望：
```
HTTP/1.1 401 Unauthorized
Server: Apache
WWW-Authenticate: Basic realm="SYNO_WebDAV Storage"
```
证书 `subject=CN=<hostname>.synology.me`、`issuer=Let's Encrypt`、SAN 同名 → 确认 NAS hostname，可与 Jellyfin `ServerName` 互证同一台设备。

### 5) 全端口确认入口面
`nmap -Pn -p- <IP>`：本例同机开放 3003 NAStool、5006 群晖 WebDAV、8096 Jellyfin、9091 Transmission、9117 Jackett、6690 Synology Drive、8443 ASUS 管理面、21115-21117（RustDesk 默认端口族）。

## 判据汇总
1. `Server: httpd/3.0` + `/Main_Login.asp` + `prod_madelName` 明确型号 = ASUSWRT 管理面；
2. `/Nologin.asp` 回显访问者公网 IP = 确认对公网提供服务，非内网镜像；
3. 5006 的 Basic realm + 证书 CN = 同主机群晖身份，可把多端口归并到同一运营者资产。

## 失败时的常见原因
- 只请求 `/` 看到一段 JS 跳转就判"空页面"：必须跟到 `/Main_Login.asp`。
- 80/443 可能被前置拦截而 8443 正常：**不要因 80/443 变 ECONNREFUSED 就判整 IP 被封**，逐端口复测（本例 80/443 持续 ECONNREFUSED 而 5006/8096/8443/9117/3003 全部正常 → 端口被关/前置拦截）。
- 未加 `--noproxy '*'`：代理改写或 CONNECT 失败 → 假阴性。
- 证书 SNI 不填会拿到默认证书，判身份必须显式 `-servername`。

## 后续利用
- 8443 是独立于群晖的第二管理入口；弱口令验证仅限授权额度（≤50 次/入口、≤5 分钟），先确认无锁定策略；
- 5006 WebDAV 的 Basic 认证同样是口令面（先把 401 + `WWW-Authenticate` 记成"存在"，别误判为不存在）；
- 3003/8096/9091/9117 等旁路服务逐个做版本指纹，勿只盯路由器。