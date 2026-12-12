# Cisco Expressway / VCS 未认证 SIP 指纹（TANDBERG/4144）

## 0. 前置条件
- 目标 5060/tcp（或 udp）与 5061/tcp 对探测源可达，无需任何凭据/注册/Agent。
- 需要一个"像样"的 SIP 请求：To/From 里带目标域名，Via 随便写本地地址，Max-Forwards: 0 防止被转发出去。
- TLS 面（5061）必须给 SNI，否则多租户/多 vhost 部署可能拿不到正确证书或直接被拒。

## 1. 一条 OPTIONS 拿精确版本（核心）
```bash
# 5060/tcp 明文 SIP
printf 'OPTIONS sip:<TARGET_DOMAIN> SIP/2.0\r\nVia: SIP/2.0/TCP 127.0.0.1:5099;branch=z9hG4bK-probe1\r\nMax-Forwards: 0\r\nFrom: <sip:probe@probe.invalid>;tag=p1\r\nTo: <sip:<TARGET_DOMAIN>>\r\nCall-ID: probe-3858@probe.invalid\r\nCSeq: 1 OPTIONS\r\nContent-Length: 0\r\n\r\n' \
  | timeout 8 openssl s_client -quiet -connect <TARGET_HOST>:5060 2>/dev/null
# 注：若 5060 是明文，可用 nc/bashes；上面写法仅为演示"原样发字节"，实际用下面 python 更稳。
```

```python
# sip_opt_probe.py  <host> <port> [tls] [sni]
import socket, ssl, sys
host, port = sys.argv[1], int(sys.argv[2])
use_tls = len(sys.argv) > 3 and sys.argv[3] == "tls"
sni = sys.argv[4] if len(sys.argv) > 4 else host
req = (
    f"OPTIONS sip:{sni} SIP/2.0\r\n"
    f"Via: SIP/2.0/TCP 127.0.0.1:5099;branch=z9hG4bK-probe1\r\n"
    f"Max-Forwards: 0\r\n"
    f"From: <sip:probe@probe.invalid>;tag=p1\r\n"
    f"To: <sip:{sni}>\r\n"
    f"Call-ID: probe-3858@probe.invalid\r\n"
    f"CSeq: 1 OPTIONS\r\n"
    f"Content-Length: 0\r\n\r\n"
).encode()
s = socket.create_connection((host, port), timeout=8)
if use_tls:
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    s = ctx.wrap_socket(s, server_hostname=sni)
s.sendall(req)
print(s.recv(4096).decode("utf-8", "replace"))
```
运行：
```bash
python3 sip_opt_probe.py <TARGET_HOST> 5060
python3 sip_opt_probe.py <TARGET_HOST> 5061 tls <TARGET_DOMAIN>
```

## 2. 判据（命中长这样）
```
SIP/2.0 200 OK
Server: TANDBERG/4144 (X14.0.7)          <-- 产品+VCS 版本，直接可读
Supported: path,outbound,gruu
Content-Type: text/xml
Content-Length: 85

<?xml version="1.0" encoding="utf-8"?><info><timestamp>1794080321</timestamp></info>
```
- `Server: TANDBERG/4144` 是 Cisco Expressway/VCS 的固定产品串（4144 = 产品代号），括号里就是精确软件版本（如 X14.0.7）。
- 200 OK + `<info><timestamp>` 说明这是 Expressway 的 SIP 服务本身在应答，不是中间盒/负载均衡伪造。
- 同一台机器上 5060 与 5061 通常给同一版本，可交叉印证。

## 3. TLS 面（5061）顺带取证
```bash
echo | openssl s_client -connect <TARGET_HOST>:5061 -servername <TARGET_DOMAIN> -showcerts 2>/dev/null \
  | openssl x509 -noout -subject -issuer -ext subjectAltName
```
可拿到：证书 subject（组织名）、issuer、SAN 里的**内部集群名**（如 collab-edge.<org>.<tld>，常常公网 NXDOMAIN）——为后续子域枚举/横向测绘提供真实主机名。

## 4. 8443 定性：MRA 反向代理 ≠ 管理后台
```bash
curl -sk -D - -o - 'https://<TARGET_HOST>:8443/login' -H 'Host: <TARGET_DOMAIN>'
```
命中：
```
HTTP/1.1 400 Bad Request
server: CE_E
content-length: 65

<html><head><title>Bad Request</title></head><body></body></html>
```
- `server: CE_E` = Expressway-E（Edge）的 MRA 反向代理，只接注册/呼叫类请求，不是 Web 管理界面。
- 管理面通常在单独的 443/其他端口，且对源 IP 有 ACL；若管理面 `connection refused`，说明该端口未对被探测网段开放，不要在 8443 上盲爆登录。
- 结论：8443 上出现 CE_E 只证明"边界组件确实暴露"，不构成可直接利用的入口。

## 5. 常见失败原因
- 用了 UDP 但服务只开 TCP（或反之）：5060 两种都试，别只试一种。
- `Max-Forwards` 没设成 0：请求被代理转发出去，回 404/超时，看着像"没服务"。
- To/From 里的域名与目标 vhost 不一致：部分部署按域匹配，直接 404 或改写到别处。
- 5061 没给 SNI：拿不到证书或 TLS 握手失败。
- 上游 ACL/WAF 只放行合作方网段：换出口 IP 或从目标同区域节点复测；UDP 分片被中间盒丢弃也常见。
- 把 400 Bad Request（CE_E）当成"目标有漏洞"或当成"管理后台存在"：它只是 MRA 代理的正常拒绝。

## 6. 拿到版本之后
- TANDBERG/4144 的 X 系列版本对应 Cisco Expressway/VCS 的发布线，可按精确版本去 Cisco 安全通告检索（重点看管理 UI 与 MRA 规则相关 CVE）。
- 版本本身只是攻击面定位；真正可打的面通常是：管理 UI（443/其他端口，需 ACL 命中）、MRA 上的 SIP 规则、以及证书里泄露的内部主机名对应的其他资产。