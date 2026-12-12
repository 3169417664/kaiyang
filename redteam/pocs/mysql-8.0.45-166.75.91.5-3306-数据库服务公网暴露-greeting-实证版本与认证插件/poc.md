# MySQL 8.0.45 3306 公网暴露复现（CONNECT 隧道版 + 直连版，greeting 取证）——go-baijia 站群集群 ≥9 台同款

## 结论
go-baijia.com.cn 站群集群至今 **≥9 台宿主机** MySQL 3306 均对公网暴露（非回环绑定），TCP 建立后不发任何请求、静默读首包即收 protocol-10 greeting，全部同版本 **8.0.45** + auth plugin **mysql_native_password**（无 caching_sha2 加固，握手 salt 无认证即可读 → 可离线字典猜解/弱口令爆破面）：
- 源站 **166.75.91.5:3306**（2026-11-03 00:16 UTC+8，经 mihomo CONNECT 隧道实证，finding #73 confirmed）
- 主站集群第二宿主机 **166.75.90.253:3306**（2026-11-03 12:25 UTC+8，macOS 本机直连实证，finding #499 confirmed）
- 站群宿主五台 **166.75.90.239-252 段**（同版本同插件，finding #508 confirmed）
- 站群宝塔管理宿主两台 **166.75.92.62:3306 / 45.115.126.242:3306**（2026-11-03 12:46 UTC+8，macOS 本机直连实证，finding #8 confirmed，本段新增）

⇒ 集群全部实例弱口令暴露面同款等效，任一实例口令命中即拖取站群业务库。全部轮次仅 greeting 定性，零认证尝试（凭据爆破归规划者另派）。

## 原始证据一：源站 166.75.91.5（2026-11-03 00:16 UTC+8 前后，CONNECT 隧道）
HEX（首包 payload 74 字节）：
```
4a0000000a382e302e3435006072140472336b6157381d5a00ffffff0200ffdf15
000000000000000000005031425d797a146b567a4a0e006d7973716c5f6e617469
76655f70617373776f726400
```
解析：`4a 00 00 00`（包长 74）+ `0a`（protocol=10）+ `382e302e3435 00` = "8.0.45\0" + salt-8B `6072140472336b61` + `00` + capability 低 2B `ffdf` + … + salt-12B + `00` + `6d7973716c5f6e61746976655f70617373776f726400` = "mysql_native_password\0"。

## 原始证据二：集群第二宿主机 166.75.90.253（2026-11-03 12:23~12:26 UTC+8，本机直连，无代理）
端口面（naabu connect 层，30 端口保守扫描）：
```
naabu -host 166.75.90.253 -p 21,22,25,80,143,443,888,1433,3306,33060,3389,5000,5432,5900,6379,6380,7001,8000,8008,8080,8081,8443,8888,9090,9200,10573,11211,15672,25683,27017 -s connect -rate 2 -c 1 -timeout 3000 -silent
```
实测：166.75.90.253 共 7 端口 open（443 / 80 / 3306 / 888 / 25683 / 33060 / 10573）。connect 层 open 不算数，逐口做应用层判真。

greeting 证据（连接后不发任何数据，settimeout(6) 被动读）：
```
bytes=78 hex=4a0000000a382e302e34350012b31b040f6c14180158160d00ffffff0200ffdf15000000000000000000000e3f351e675f493c71147105006d7973716c5f6e61746976655f70617373776f726400
```
解析：包长 0x4a=74（+4B 包头=总 78B）+ protocol=10 + "8.0.45\0" + salt + capability `ffdf` … + 结尾 "mysql_native_password\0"。

## 原始证据五/六：站群宝塔管理宿主两台 166.75.92.62 / 45.115.126.242（2026-11-03 12:46 UTC+8，macOS 本机直连，零认证）
python3 i512/probe512.py（socket.create_connection timeout=3s + 建立后不发任何字节被动 recv 4s），产物 data/tasks/4/i512/portscan512.json：

- **166.75.92.62:3306**：connect 成功 dt=0.046s（非 filtered），recv 74B greeting：
```
4a0000000a382e302e34350065ea1b0477271d01071b764200ffffff0200ffdf15000000000000000000001f47476e1f13430c3a124a55006d7973716c5f6e61746976655f70617373776f726400
```
- **45.115.126.242:3306**：connect 成功 dt=0.042s，recv 74B greeting（同版本同插件，仅 salt 随机段不同）：
```
4a0000000a382e302e343500b7ea1b0410520f515a7f7c6f00ffffff0200ffdf15000000000000000000001d71682d1628352a7e4c0c21006d7973716c5f6e61746976655f70617373776f726400
```
两台均解析 protocol=10、server version='8.0.45'、auth plugin name='mysql_native_password'。

### 归属自证双重坐实（本轮两台 = 站群宿主机，非无关第三方）
1. **10573 宝塔自签证书指纹等值**：两台 10573 端口 TLS 证书 der_sha256=`916e8a41f358c73605ea5c4be715da242dcb048e646daf4e7872acba7e345a5a`，与站群五台宿主（166.75.90.239-252）共享的宝塔面板自签证书**逐字节相同**（issuer CN=宝塔面板，subject CN=166.75.92.62，SAN 含 IP:166.75.92.62 + IP:45.115.126.242）。
2. **443 证书互相等值且绑定站群租户域**：两台 443 证书互相逐字节相同，subject CN=about-baijia.com.cn（站群租户域，LE YE2）。

### 归属自证通用打法（宝塔宿主池判同集群的硬判据）
同一宝塔宿主池跨机 10573 自签证书逐字节相同（der_sha256 等值比对）⇒ 同集群/同批次部署；比端口面、banner、HTTP 指纹更硬。步骤：`openssl s_client -connect <IP>:10573 -showcerts </dev/null 2>/dev/null | openssl x509 -outform der | sha256sum`，跨机比对哈希；再交叉核对 issuer CN=宝塔面板 与 SAN IP 列表。

## 前置条件
- 直连版：任意可发原始 TCP 的环境（示例 python3），无需代理；
- 代理版（mihomo 环境）：本机 HTTP 代理 `127.0.0.1:17890`（TUN/fake-ip 环境，出口为第三方公网 IP，等同公网路径）。

## 复现步骤
### 直连版（三步，最简）
1. naabu connect 扫描确认 3306 在 open 列表（命令见证据二；-rate 2 -c 1 保守参数防漏报）；
2. 连接后不发任何请求、静默读首包：
```python
#!/usr/bin/env python3
# 用法: python3 probe_direct.py <HOST> <PORT>
# 判据: 只有收到应用层字节才算端口真实开放（TCP connect 成功不算数）
import socket, sys
host = sys.argv[1]; port = int(sys.argv[2])
s = socket.create_connection((host, port), timeout=8)
try:
    s.settimeout(6)
    data = s.recv(4096)
except socket.timeout:
    data = b""
if data:
    print("OPEN, greeting bytes =", len(data))
    print("HEX =", data.hex())
    print("RAW =", "".join(chr(c) if 32 <= c < 127 else "." for c in data))
else:
    print("TCP connect OK but zero bytes -> NOT conclusive")
s.close()
```
   `python3 probe_direct.py 166.75.92.62 3306`（或 45.115.126.242）→ 期望 74B greeting。
3. 判据：HEX 含 `382e302e3435`（"8.0.45"）且结尾含 `6d7973716c5f6e61746976655f70617373776f7264`（"mysql_native_password"）⇒ 数据库公网暴露实锤 + 弱口令离线猜解面成立；再用 10573 证书指纹比对做集群归属自证。

### 代理版（CONNECT 隧道，判据引用知识库「端口开放判定判据：代理 CONNECT 假成功陷阱 + 以应用层数据为准」）
1. 证代理可转发 22（对照）：`python3 probe_ports.py github.com 22` → 期望 `SSH-2.0-…` banner。若零字节 ⇒ 代理节点屏蔽 22，对目标 22 记"不可判定"。
2. 证代理可转发 3306（对照）：`python3 probe_ports.py db4free.net 3306` → 期望 MySQL greeting（公开测试库）。排除代理假成功干扰。
3. 打目标：`python3 probe_ports.py 166.75.91.5 3306` → `OPEN` + greeting hex，解析出 `8.0.45` + `mysql_native_password` 即实锤。

等价探针脚本（probe_ports.py，CONNECT 隧道版）：
```python
#!/usr/bin/env python3
# 用法: python3 probe_ports.py <HOST> <PORT> [PROXY_HOST] [PROXY_PORT]
# 判据: 只有收到应用层字节才算端口真实开放（CONNECT 200 不算）
import socket, sys

host = sys.argv[1]; port = int(sys.argv[2])
ph = sys.argv[3] if len(sys.argv) > 3 else "127.0.0.1"
pp = int(sys.argv[4]) if len(sys.argv) > 4 else 17890

s = socket.create_connection((ph, pp), timeout=10)
s.sendall(f"CONNECT {host}:{port} HTTP/1.1\r\nHost: {host}:{port}\r\n\r\n".encode())
buf = b""
while b"\r\n\r\n" not in buf:
    chunk = s.recv(4096)
    if not chunk: sys.exit("proxy closed")
    buf += chunk
head, _, rest = buf.partition(b"\r\n\r\n")
if b" 200" not in head.split(b"\r\n")[0]:
    sys.exit(f"CONNECT failed: {head.split(b'\r\n')[0]!r}")
# 静默读应用层首包（MySQL greeting / SSH banner 等服务端主动推送）
try:
    s.settimeout(6)
    data = rest or s.recv(4096)
except socket.timeout:
    data = b""
if data:
    print("OPEN, app-layer bytes:")
    print("HEX =", data.hex())
    print("RAW =", "".join(chr(c) if 32 <= c < 127 else "." for c in data))
else:
    print("TCP open via CONNECT but zero app-layer bytes -> NOT conclusive")
s.close()
```

## 判定成立条件（全部满足）
1. 直连版：naabu open + 应用层 greeting 解析成功；代理版另需两个对照组（github.com:22、db4free.net:3306）同代理均返回应用层数据 ⇒ 通道真实；
2. 目标 3306 返回 protocol-10 greeting，版本串/auth plugin 解析成功；
3. 同机对目标的代表性端口（21/22/23/25/110/143/3389/5432/5900 等）应用层复核零字节 ⇒ 排除"全假成功"式误报；
4. 集群归属：10573 宝塔自签证书 der_sha256 跨机等值 + 443 证书绑定站群租户域（本条两台的双重坐实路径）。

## 失败时常见原因
- 对照组也零字节 → 代理节点屏蔽该端口，目标结论记"不可判定"，别下"未暴露"；
- 目标零字节 → 3306 只绑 127.0.0.1/内网、防火墙拦、或服务未起；connect open 但零字节 = ACL 半开，记不可判定；
- naabu 并发/速率拉太高会漏报假阴性 → 用 -rate 2 -c 1 保守参数；
- CONNECT 返回非 200 → 代理 ACL 拒绝该目的地，换出口再验；
- mihomo TUN/fake-ip 下"直连成功"可能是透明代理假象 → 一律以应用层数据为准；
- greeting 里 auth plugin 为 `caching_sha2_password`（8.0 默认）→ 加固配置，爆破仍可行但需支持该插件的客户端，离线猜解面与本条不同；
- 10573 证书比对时若哈希不等值 → 不能直接判无关，先看 issuer CN 与 SAN（宝塔自签证书重建过会换指纹），改用 443 证书/响应头等值交叉验证。

## 证伪条件
不经代理直连复核：若任一台 3306 零字节或版本串与 `8.0.45` 不符，则该台结论作废（防火墙后续收窄 greeting 不可读、或版本串/auth plugin 变更同理逐台作废）。已完成的直连复核：166.75.90.253（第二轮）、166.75.92.62 / 45.115.126.242（本轮）均通过。

## 后续动作
- 弱口令认证面：root/test/网站用户名等候选 → 可复用知识库「MySQL 8.x 免认证账户名枚举预言机（auth 插件切换差分）+ TLS 全认证弱口令客户端」（166.75.90.253 已实测有效：AuthSwitch 差分可区分账户存在/不存在）与「MySQL root 空口令远程直连检测（只读取证脚本）」的握手套路；注意同类「暴露数据库/SSH 弱口令探测」负面情报：某靶标 MySQL 8.4.7 握手可拿但常规字典弱口令全灭，爆破前先掂量字典质量。本轮两台均只做 greeting 定性，未做任何用户名/口令尝试（凭据爆破归规划者裁后另派）。
- 拿到凭据后只读取证：`select version(),current_user(),@@hostname;` + 库表清单，勿写操作。