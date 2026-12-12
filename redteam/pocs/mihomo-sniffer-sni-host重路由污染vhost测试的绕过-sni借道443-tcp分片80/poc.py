## 问题
本机 mihomo(Clash 内核) TUN/fake-ip 环境：CONNECT 到真实 IP 后，sniffer 嗅 TLS ClientHello 的 SNI / HTTP 首包的 Host 头，按域名 override-destination 重路由 → 自定义 Host/SNI 的 vhost 测试请求全部被送到第三方域名的公网真实服务器（admin.com→ULSAH 书站、baijia.com→gaotu），响应被污染。

## 手法A：SNI 借道（443，最可靠）
ClientHello SNI 固定用【授权目标域名】（mihomo 按它路由，恰好落回同一台源站），HTTP 层 Host 头换成待测候选：
```python
s.sendall(f"CONNECT {REAL_IP}:443 HTTP/1.1\r\nHost: {REAL_IP}:443\r\n\r\n".encode())
# 收 200 后:
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
ss = ctx.wrap_socket(s, server_hostname="go-baijia.com.cn")   # SNI 借道
ss.sendall(f"GET / HTTP/1.1\r\nHost: {候选域名}\r\n...\r\n\r\n".encode())  # Host 头才是 nginx 选 vhost 的依据
```
前提：授权目标域名与待测 IP 是同一台源站（借道路由落点=目标源站）。

## 手法B：TCP 分片（80 明文）
mihomo sniffer 只嗅连接首包；首包不含完整 Host 行则嗅探失败、不重路由，按 CONNECT IP 直连：
```python
s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
s.sendall(b"GET / HTTP/1.1\r\n")     # 首段：仅请求行
time.sleep(0.3)                       # 确保两个独立 segment
s.sendall(f"Host: {候选域名}\r\n...\r\n\r\n".encode())   # 次段：Host 在这里
```

## 出口干净性判据（必做，否则不得采信任何 vhost 结论）
对照组 Host: <授权目标域名> 必须回目标站真实内容指纹（本例 tracker data-site="1356"/主题 gobaijiacomcn）；回任何第三方内容（AmazonS3/书站/教育站）= 出口仍被污染。双通道交叉：80 分片与 443 借道对同一 Host 结果应一致。

## 附带判定
- SNI=IP 字面量：mihomo 无域名可嗅、按 IP 直连；源站对 IP SNI 下发的是 default ssl server 证书（与主站证书不同），返回 default 404 页——可用来摸 default vhost 与默认证书。
- 证书 SAN 反查：借道 SNI 后 getpeercert → openssl x509 看 SAN，泄露同证书其它域名。