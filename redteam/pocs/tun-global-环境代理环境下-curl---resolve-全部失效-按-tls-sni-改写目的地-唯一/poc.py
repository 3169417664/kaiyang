## 症状
在一台装了 Clash Verge / mihomo（TUN + auto-route）且环境里有 http_proxy/https_proxy 的 Windows 机器上：
- `curl --resolve host:443:1.2.3.4 https://host/` 取回的是"域名真实 IP"的内容，不是 1.2.3.4 的内容；
- 把 1.2.3.4 换成一个根本不可路由的地址（如 192.0.2.1），依然 200；
- 换 `--connect-to`、`--interface <物理网卡IP>` 同样无效。
结果：所有"连到了某 IP"的结论都不可信，会把 A 机的证据记到 B 机头上。

## 根因（两层，各自独立）
1. 环境代理层：`http_proxy/https_proxy/all_proxy` 指向本地 HTTP 代理（本例 127.0.0.1:21100，带 Basic 认证，且对 TLS 做 MITM）。curl 只把域名交给代理，CONNECT 目标恒为代理地址，--resolve 完全未参与。
2. TUN 层：Clash Verge 的 `verge-mihomo` 建了名为 Meta 的 TUN 网卡并 auto-route 成默认路由（Find-NetRoute 任意远端 IP 都返回 InterfaceAlias=Meta / NextHop=198.18.0.2）。mihomo 在 global/rule 模式下开启 SNI 嗅探：读到 ClientHello 里的 SNI 后，把目的地改写成该域名，由出口节点重新解析 DNS 并连接。于是"你指定的 IP"被丢弃。
   - DNS 侧还会返回 fake-ip（198.18.0.0/16），这层只影响本地解析，不决定出站。

## 三条判据（快速自检，别猜）
1. `curl -v ... | findstr CONNECT`：CONNECT 显示 127.0.0.1:21100 → 走了代理；显示你指定的 IP 但内容仍是域名真容 → TUN 按 SNI 改写。
2. 把目的 IP 换成不可路由地址（192.0.2.1 / 203.0.113.1）+ 正常 SNI 再发一次：**仍然成功 = 指定 IP 是装饰**。
3. 同一 IP 不带 SNI 再发一次：**超时/连接失败 = 说明无 SNI 时 IP 是被真正使用的**，反证有 SNI 时被改写。

## 钉 IP 的唯一可靠写法（Python 标准库，已实测）
```python
import socket, ssl
ip, port, host, path = "35.234.41.165", 443, "92728065-faz.mm555.co", "/Member/Login"
s = socket.create_connection((ip, port), timeout=15)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE
s2 = ctx.wrap_socket(s)          # 关键：不传 server_hostname → ClientHello 不含 SNI
s2.sendall(("GET %s HTTP/1.1\r\nHost: %s\r\nUser-Agent: Mozilla/5.0 ...\r\nConnection: close\r\n\r\n" % (path, host)).encode())
buf = b""
while True:
    c = s2.recv(65536)
    if not c: break
    buf += c
head, _, body = buf.partition(b"\r\n\r\n")
print(head.split(b"\r\n")[0], len(body))
```
- 拿证书 CN/SAN：`der = s2.getpeercert(binary_form=True)`，手工拼 PEM（`base64.encodebytes(der)`，注意新版 Python 已没有 `ssl.DER_cert_to_PEM_cert`），写临时文件后 `ssl._ssl._test_decode_cert(fn)` 解析 subject/subjectAltName。
- 注意：即使钉住了 IP，TCP 仍从 TUN 的出口节点出去（不是本机公网 IP）；要证明"某 IP 是源站"应同时看「公共 DNS（DoH）解析结果 + 该 IP 的证书 CN/SAN + Host 头响应」。

## 配套结论
- 判定"IP 是不是源站"：用 DoH（`curl -k "https://dns.google/resolve?name=<域名>&type=A"`）看真实 A/CNAME，别用本机 nslookup（会被 fake-ip/dns-hijack 污染）。
- 判定"vhost 是否存在"：无 SNI 连源站 + 不同 Host 头，200 且 Content-Length: 0 通常意味"无此 vhost，走了默认 server 兜底"；证书 CN 才是默认 vhost 的真身。
- 判定"是否 IP 被封"：被封页往往自曝出口 IP 与国家，且先于 vhost 路由（任意路径/任意 Host 同一页同一 sha1）。此时所有 403 都是噪声，不是访问控制信号。
- MITM 代理识别：同一 URL 经代理报 `schannel: SEC_E_UNTRUSTED_ROOT`，加 --noproxy 不加 -k 却 200 → 代理换了证书。