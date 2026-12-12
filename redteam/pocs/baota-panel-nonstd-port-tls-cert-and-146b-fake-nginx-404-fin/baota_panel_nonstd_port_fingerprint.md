# 宝塔面板非标端口管理面指纹识别（实证记录）

## 目标与结论
- 目标：`27.50.59.238`（业务主站在 80/443，另有 888）
- 结论：`40220/tcp` 是宝塔面板管理面（面板 SSL + 安全入口屏蔽），当前仅证明**管理端口可被公网直达**，未取得登录凭据/任何三件套。
- 影响：宝塔面板登录成功 = 服务器 root 级入口，价值显著高于同机普通 Web 管理员面；本轮因安全入口未列出，建议下一轮定向评估（入口路径枚举 / 面板版本 CVE / SSL 面）。

## 一、全端口扫描（账目必须闭合）
```
nmap -Pn -sS -p- --max-retries 1 --host-timeout 900s --min-rate 1500 -T4 27.50.59.238 -oN fulltcp_all.txt
```
输出：
```
Not shown: 64525 filtered ports, 1005 closed ports
PORT      STATE SERVICE
22/tcp    open  ssh
80/tcp    open  http
443/tcp   open  https
888/tcp   open  accessbuilder
40220/tcp open  unknown
```
64525 + 1005 + 5 = 65535，账目闭合；`40220` 为全区间唯一非标开放端口。

## 二、证书定性（归属证据）
```
openssl s_client -connect 27.50.59.238:40220 -servername api.web3fund.top </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -serial -dates -ext subjectAltName
```
输出：
```
subject= C = CN, O = 27.50.59.253, CN = 27.50.59.253
issuer = C = CA, O = 宝塔面板, CN = 宝塔面板
serial  = 87175978
notBefore = Mar  6 18:22:21 2026 GMT
X509v3 Subject Alternative Name:
    IP Address:27.50.59.253, IP Address:27.50.59.238
```
要点：
- issuer `O=宝塔面板`（本地 CA）⇒ 面板自身签发的「面板 SSL」证书；
- subject/SAN 全是 **IP 型**，且 SAN 同时包含 `.253` 与 `.238`（证书在邻机生成/共用，说明同族资产）；
- 与同机 443 的 Let's Encrypt 业务证书（`CN=api.<业务域>`）完全不同 ⇒ 两个独立栈。

TLS 层另有旁证：TLS1.2/1.3、不支持 h2、TLS1.2 套件为 OpenSSL 默认全集（含 CAMELLIA/ARIA），与同机 443 的 nginx 裁剪套件表不同。

## 三、应用层基线 + Host 消歧
```
curl -sS -k --noproxy '*' -A "$ARTEX_UA" \
  --resolve api.web3fund.top:40220:27.50.59.238 \
  -H "Host: <H>" -D - "https://api.web3fund.top:40220/"
```
`H` 依次取：`27.50.59.238`、`api.web3fund.top`、`<主域>`、`<admin子域>`、`<app子域>`、`<h5子域>`、`127.0.0.1`

结果：全部
```
HTTP/1.1 404 Not Found
Content-Type: text/html
Content-Length: 146
Server: nginx

<html><head><title>404 Not Found</title></head><body><center><h1>404 Not Found</h1></center><hr><center>nginx</center></body></html>
```
- 6 个 Host 的 body sha256 前 16 位均为 `55f7d9e99b8e2d4e` ⇒ 无 vhost 区分，capture-all；
- 同机基线对比：888 → 548B、80 → 917B、443 → 454B，该端口 146B，逐字节不同 ⇒ 独立服务；
- 该 146B/`55f7d9e99b8e…` 正文是宝塔面板安全入口门的稳定指纹（知识库另一例：`156.239.14.218:10126` 同 sha，见 KB #510）。

## 四、判 404 是谁生成的
```
curl -sS -k -I --noproxy '*' --resolve api.web3fund.top:40220:27.50.59.238 \
  "https://api.web3fund.top:40220/"
```
输出：
```
HTTP/1.1 404 NOT FOUND
Content-Type: text/plain; charset=utf-8
Server: nginx
Content-Length: 0
Date: ...
```
- reason 全大写 `NOT FOUND` + `text/plain` + `CL: 0` + 头次序 `CT → CL → Server → Date`：不是 nginx 自身生成的 404；
- 结合 GET 的伪 nginx 404 页 ⇒ 前台是一套非 nginx 实现（Go/Python 栈）在伪装，与「面板安全入口未匹配统一 404」一致。

## 五、确认不承载业务
```
POST https://api.web3fund.top:40220/api/admin/login/challenge
{"address":"0x5A00...94E0"}   → 404 / 146B
{"address":"0xA6Ba...293c"}   → 404 / 146B
```
两次均无 200/403 差异 ⇒ 该端口不承载业务 API，管理员登录三件套不要在此找。

## 六、下一步（本端口）
1. 安全入口路径枚举（字典 / 站点目录名 / 面板安装记录泄露），判据用 KB #510 的 Set-Cookie 路由 oracle，不要只看 404 长度；
2. 拿到入口后再判面板版本（`/api/panel/get_panel_info` 等）并对照面板 RCE/信息泄露；
3. 面板 SSL 面本身（证书有效期、是否允许弱协议）价值低，仅作归属佐证。
