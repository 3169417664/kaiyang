# TLS 弱配置：443 启用已废弃 TLSv1.1 + 静态 RSA 密钥交换套件（无前向保密）

## 结论 / 判定
- 服务端 443 仍接受 TLSv1.1（RFC 8996 已废弃），并提供 TLS_RSA_WITH_AES_128/256_CBC_SHA 等静态 RSA 密钥交换套件（无前向保密）→ 协议降级风险 + 私钥泄露后历史密文可被解密（利用均需 MITM 前置），severity=low。
- 整体评级 A：SSLv3 / TLSv1.0 已禁用，无 RC4 / 3DES / EXPORT / DHE，Heartbleed 与 CCS 注入均不成立。
- 适用面：任意暴露 443 的 TLS 服务（nginx 或其他），资产侦察阶段即可一键判定。

## 前置条件
1. 网络可直连目标 443。本机若配了全局代理必须绕过：curl 加 `--noproxy '*'`；python 原生 socket 不走 http_proxy，但要确认出口真实可达（本次实测经 utun5 直连）。
2. nmap ≥7.9（自带 ssl-enum-ciphers / ssl-heartbleed / ssl-ccs-injection 脚本）。
3. python3 + OpenSSL：OpenSSL 3.x 默认 SECLEVEL>=1 会拒绝 TLS1.1/CBC 协商，`set_ciphers` 必须带 `@SECLEVEL=0`。
4. SNI：传目标实际域名（本次实测用 qkcard.com，证书属于该域名）；只测协议开关时可省略。

## 复现步骤与判据
### 1) 套件枚举（服务端广告）
```bash
nmap -p 443 -Pn --script ssl-enum-ciphers 43.161.253.243
```
判据：输出含 `| TLSv1.1:` 段 ⇒ 废弃协议被广告支持；含 `TLS_RSA_WITH_*` ⇒ 存在静态 RSA 套件（无前向保密）。
实测回显（节选）：
```
| TLSv1.1: TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA (ecdh_x25519) - A
|         TLS_RSA_WITH_AES_128_CBC_SHA (rsa 2048) - A
| least strength: A （无 SSLv3 / TLSv1.0 / RC4 / 3DES / EXPORT / DHE）
```

### 2) TLS1.1 真握手（区分“广告”与“真可用”，必做）
```bash
python3 -c "import ssl,socket;ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT);ctx.check_hostname=False;ctx.verify_mode=ssl.CERT_NONE;ctx.minimum_version=ssl.TLSVersion.TLSv1_1;ctx.maximum_version=ssl.TLSVersion.TLSv1_1;ctx.set_ciphers('ALL:@SECLEVEL=0');s=ctx.wrap_socket(socket.create_connection(('43.161.253.243',443),timeout=8),server_hostname='qkcard.com');print(s.version(),s.cipher())"
```
判据：打印 `TLSv1.1 ('ECDHE-RSA-AES128-SHA', 'SSLv3', 128)` ⇒ TLS1.1 实际完成握手，弱协议成立。
对照组（同脚本 min/max 改为 `TLSVersion.TLSv1`）⇒ `ssl.SSLError: TLSV1_ALERT_PROTOCOL_VERSION` ⇒ TLS1.0 已禁（好的一面，写报告时注明避免误判）。

### 3) 静态 RSA 套件真握手（无前向保密）
```bash
python3 -c "import ssl,socket;ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT);ctx.check_hostname=False;ctx.verify_mode=ssl.CERT_NONE;ctx.minimum_version=ssl.TLSVersion.TLSv1_2;ctx.maximum_version=ssl.TLSVersion.TLSv1_2;ctx.set_ciphers('AES128-SHA:ALL:@SECLEVEL=0');s=ctx.wrap_socket(socket.create_connection(('43.161.253.243',443),timeout=8),server_hostname='qkcard.com');print(s.cipher())"
```
判据：`cipher=('AES128-SHA', 'SSLv3', 128)` 握手成功 ⇒ 静态 RSA 密钥交换可用；套件名不以 ECDHE/DHE 开头即无前向保密。

### 4) 反向排除（防止误升级严重度）
```bash
nmap -p 443 -Pn --script ssl-heartbleed,ssl-ccs-injection 43.161.253.243
```
判据：两者均 NOT VULNERABLE ⇒ 维持 low，不升 medium。

## 失败时的常见原因
- Python 报 `no protocols available` / 无可选 cipher：OpenSSL 3.x 安全级别默认禁 TLS1.1 与 CBC —— `set_ciphers` 必须带 `'@SECLEVEL=0'`；
- 连接被 reset / 超时：流量被本机代理劫持，先绕代理（`--noproxy '*'`）或确认直连出口再测；
- nmap 显示支持但 python 握手被拒：中间盒/CDN 代答或 SNI 不匹配，`server_hostname` 换成证书对应域名重试；
- 只有 nmap 一手证据时不要直接下结论：务必拿到第 2 步的真握手回显再判“成立”。

## 修复建议（写给甲方）
`ssl_protocols TLSv1.2 TLSv1.3;` 并将 `ssl_ciphers` 收敛为仅 ECDHE 套件（移除 TLS_RSA_WITH_* 与纯 CBC）。