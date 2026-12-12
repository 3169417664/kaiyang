# BIND 权威 DNS（TCP 53）：CHAOS version.bind 版本泄露 + 权威区源站 A 记录直出

## 适用面
站点前置 Cloudflare/CDN，但源站自己对公网跑 BIND 权威 DNS（53/TCP 开放）。DNS 面不经过 CDN：向源站 DNS 直接查业务域名 A 记录，应答里的 IP 就是源站真实 IP —— 这是比证书 CN 反查/CT 日志更直接的源站定位信道。version.bind 则给出精确版本用于版本定位（本例 9.16 分支已 EOL，CVE 语料多为 DoS/缓存类，未发现 RCE 路径）。

## 前置条件
- 源站 IP 已知（端口扫描/FOFA 定位），53/TCP 公网可达（直连与 SOCKS 中继两路均通即可）。
- 无需任何认证。
- 工具：python3 原生 socket（TCP 长度前缀 + DNS 报文），或 `dig +tcp -c CHAOS -t TXT version.bind @<源站IP>`。

## 步骤与判据（四发）
1. **版本指纹（主判据）**：TCP 53 发标准 DNS 报文：header `id=0x4243 flags=0x0100 qd=1`，QNAME=`version.bind`，QTYPE=TXT(16)，QCLASS=CHAOS(3)。
   判据：应答 `flags=0x8500 rcode=0 an=1`，TXT 记录返回精确版本（实测 `9.16.23-RH`）。
2. **源站 IP 信道**：同通道查询 `<目标域名>` QTYPE=A。
   判据：`flags=0x8500 an=1`（AA 置位=权威应答）→ A 记录即源站真实 IP（实测 203.161.61.2，与公网解析到的 Cloudflare IP 完全不同）。
3. **对照 1 —— 非开放解析器**：查询 `example.com` A（递归对照）。
   判据：`flags=0x8105 rcode=5 REFUSED` → 不是开放解析器，无递归放大面（好事，避免误报）。
4. **对照 2 —— 无区传送**：QTYPE=AXFR(252) 请求 `<目标域名>`。
   判据：`rcode=5 REFUSED`、无记录返回 → 无全量区数据泄露，本条价值止步于信息泄露/指纹（low）。

## 失败常见原因
- **UDP 53 丢包/限速但 TCP 通**：BIND 权威通常 TCP 可用，务必用 `+tcp`/TCP socket。
- **version.bind 返回空**：管理员已关闭 CHAOS version.bind（常见加固），改试 `hostname.bind`（CH TXT）或 EDNS NSID。
- **查业务域名返回 CDN IP 而非源站**：该域的权威区不托管在这台 DNS 上（看应答 flags 是否 AA=1；0x8500 高位 AA 置位才是权威应答，此时 A 记录才可信为源站）。
- **分不清权威还是递归**：随便查一个不属于它的域名，REFUSED=仅权威；正常应答=递归开放（那是另一个问题面）。

## 最小复现脚本（python3，报文参数即实测值）
```python
#!/usr/bin/env python3
# 用法: python3 dns_probe.py <源站IP> [目标域名]
# 1) CH TXT version.bind → 精确版本; 2) IN A <目标域名> → 源站 A 记录
import socket, struct, sys

def q(name, qtype, qclass=1, qid=0x4243):
    qn = b"".join(bytes([len(l)]) + l.encode() for l in name.split(".")) + b"\x00"
    pkt = struct.pack(">HHHHHH", qid, 0x0100, 1, 0, 0, 0) + qn + struct.pack(">HH", qtype, qclass)
    return struct.pack(">H", len(pkt)) + pkt          # TCP 长度前缀

def ask(host, pkt):
    s = socket.create_connection((host, 53), timeout=10)
    s.sendall(pkt)
    ln = struct.unpack(">H", s.recv(2))[0]
    buf = b""
    while len(buf) < ln:
        buf += s.recv(ln - len(buf))
    s.close()
    return buf

host = sys.argv[1]
r = ask(host, q("version.bind", 16, 3))               # CH TXT version.bind
flags, an = struct.unpack(">H", r[2:4])[0], struct.unpack(">H", r[6:8])[0]
print(f"version.bind: flags=0x{flags:04x} rcode={flags & 0xF} an={an} tail={r[-24:]!r}")
# 判据: flags=0x8500 rcode=0 an=1, tail 内含版本串(如 b'9.16.23-RH') 即中

if len(sys.argv) > 2:
    r2 = ask(host, q(sys.argv[2], 1))                 # IN A 目标域名
    f2, an2 = struct.unpack(">H", r2[2:4])[0], struct.unpack(">H", r2[6:8])[0]
    print(f"{sys.argv[2]} A: flags=0x{f2:04x} rcode={f2 & 0xF} an={an2} tail={r2[-16:].hex()}")
    # 判据: flags=0x8500 an=1, tail 末 4 字节 hex 即源站 A 记录 IP(对照公网 Cloudflare IP 应不同)
```

## 实测样例（2026-11-06，mygiftocash.com 源站 203.161.61.2）
- CH TXT version.bind → `flags=0x8500 rcode=0 an=1`，TXT `9.16.23-RH`
- mygiftocash.com A → `flags=0x8500 an=1`，A `3600 203.161.61.2`（源站直出）
- example.com A → `flags=0x8105 rcode=5`（拒绝递归）
- AXFR mygiftocash.com → `flags=0x8105 rcode=5`（拒绝区传送）