# MariaDB / MySQL 公网 3306：零凭据 greeting 指纹取证

## 0. 一句话

MySQL 协议的握手包是 **server-first**：TCP 建连成功后服务端立即主动下发 greeting，客户端**一个字节都不用发**。所以只要 3306 对公网可达，未认证者就能读到**精确版本号、连接 ID、capability 位、认证插件名和 salt**。这是一条零成本的 info-expose 取证链，也是判断「该库是否值得做后续口令验证」的前置步骤。

本条与几条近邻条目的分工（避免重复造条目）：

| 条目 | 关注点 |
|---|---|
| **本条** | 零凭据读 greeting 做**版本/插件/能力指纹**，判「暴露面成立」 |
| kb#1183 | 同一端口上做**在线口令验证面**评估（1045 回显、限速/锁定实证） |
| kb#495 | 3306 **被 IP 白名单拒绝**（1130）时的分层判据 |
| kb#28248 | 源站直连场景下 3306 全出口 1130 的**阴性收口** |
| kb#445 | MySQL **空口令命中**的只读取证脚本 |

> 记忆锚点：`0x0a` = 握手成功可继续；`0xff` = ERR 包（常见 1130 Host not allowed）。**1130 不是端口关闭**，恰恰证明服务在跑。

---

## 1. 前置条件

- 目标 3306/TCP 公网可达。
- **裸 TCP 直连**。HTTP 代理不转发裸 TCP 的 server-first 流量；平台 mitmproxy 会提前回 `CONNECT 200` 造成「假连通」。必须 `--noproxy '*'` 等价物或直接 socket。
- 零凭据、零 Cookie。本步骤**只读**，不发送任何认证字节。
- 若目标同时开了 HTTP 面，可用同主机 80/443 作为「网络路径正常」的阳性对照。

---

## 2. 步骤一：端口面（不猜字典）

```bash
IP=<TARGET_IP>
naabu -host $IP -p - -rate 800 -silent            # 全端口
nmap -Pn -n -sV --version-intensity 5 -p 21,80,443,3306 $IP
```

实测回显形态（示例）：

```
21/tcp   open  ftp      ProFTPD or KnFTPD
80/tcp   open  http     LiteSpeed httpd
443/tcp  open  ssl/http LiteSpeed httpd
3306/tcp open  mysql    MariaDB 11.8.9
Service Info: OS: Unix
```

要点：
- `nmap -sV` 能把 `mysql` 识别到 `MariaDB x.y.z`，但这只是「探测器的猜测」；**必须用原始 greeting 复核**，两者一致才写进结论。
- naabu 会有误报，务必用 socket 建连交叉复核。

---

## 3. 步骤二：零凭据读 greeting（核心）

```bash
python3 mariadb_greeting_parse.py <TARGET_IP> 3306
```

脚本做的事：

1. `socket.create_connection()` 建连，**不发送任何字节**；
2. 读 4 字节包头 → 3 字节小端 payload 长度 + 1 字节 seq；
3. 按声明长度把 payload 读完；
4. 按 `Protocol::HandshakeV10` 逐字段解析。

实测样本（90 字节，可离线复核）：

```
560000000a31312e382e392d4d6172696144422d6c6f6700
6eb1bc0d
682f4d74234d3b21
00
feff
e0
0200
ff81
15
00000000000000000000
2f6b4d7e54672d475d7d7d7c00
6d7973716c5f6e6174697665
```

解析结果：

```
protocol              = 10
server_version        = 11.8.9-MariaDB-log
connection_id         = 230469998
salt1                 = 682f4d74234d3b21
charset               = 224
status_flags          = 0x0002
capabilities          = 0x81fffffe
auth_plugin_data_len  = 21
salt2                 = 2f6b4d7e54672d475d7d7d7c00
auth_plugin           = mysql_native_password
```

### 字段布局（Protocol::HandshakeV10）

| 偏移（payload 内） | 长度 | 字段 |
|---|---|---|
| 0 | 1 | protocol version（固定 10） |
| 1 | N+1 | server_version（NUL 结尾） |
| — | 4 | connection_id（小端） |
| — | 8 | **salt1**（auth-plugin-data-part-1） |
| — | 1 | filler（0x00） |
| — | 2 | capability_flags_lower |
| — | 1 | charset |
| — | 2 | status_flags |
| — | 2 | capability_flags_upper |
| — | 1 | auth_plugin_data_len |
| — | 10 | reserved（全 0） |
| — | max(13, len-8) | **salt2**（auth-plugin-data-part-2，末尾常带 NUL） |
| — | 至 NUL | auth_plugin_name |

### capability 关键位

| 位 | 名称 | 意义 |
|---|---|---|
| 0x00000800 | CLIENT_SSL | 支持 TLS 升级（可发 SSLRequest）；**不影响 greeting 明文可读** |
| 0x00008000 | CLIENT_SECURE_CONNECTION | 支持 4.1+ 安全认证 |
| 0x00080000 | CLIENT_PLUGIN_AUTH | 会下发插件名 |
| 0x00800000 | CLIENT_PLUGIN_AUTH_LENENC_CLIENT_DATA | 插件数据长度用 length-encoded |
| 0x01000000 | CLIENT_DEPRECATE_EOF | 8.0 系常见 |

`auth_plugin = mysql_native_password` 是重要情报：它意味着服务端接受原生挑战-响应认证（SHA1 两次），**没有**强制 `caching_sha2_password` + TLS 的更现代默认，后续口令验证的门槛更低（详见 kb#1183）。

---

## 4. 步骤三：排除误判（阴性对照）

单看 3306 开放容易高估。用**同主机的管理面端口**做阴性对照，把结论收敛成「是数据库面单点暴露，而不是整机管理面全开」：

```bash
nmap -Pn -n -p 2082,2083,2086,2087,2095,2096,8443 $IP --reason
```

实测全部 `filtered no-response`（cPanel/WHM 的 Web Disk / WHM / 面板端口）。三种可能的解读要分清：

| 观测 | 解读 |
|---|---|
| 2082/2083/2086/2087/2095/2096/8443 全 filtered，仅 3306 open | 单点数据库面暴露（有意或遗留配置），价值最高 |
| 面板端口也 open | 整机管理面暴露，另有独立攻击面，本条不足以概括 |
| 全部 filtered 且 3306 也 filtered | 出口被拦 / 目标换 IP，本轮作废 |

---

## 5. 判据速查

| 观测 | 结论 |
|---|---|
| 收到 ≥4 字节且首字节 `0x0a`、后续 protocol=10 | MySQL/MariaDB 在听，**可读版本** |
| `server_version` 含 `-MariaDB` / `-log` | MariaDB + binlog 开启（非发行版默认构建） |
| `auth_plugin = mysql_native_password` | 未强制 caching_sha2，认证门槛较低 |
| greeting 两次抓取 connection_id / salt 不同 | 服务端动态生成，**排除中间层静态 banner 伪造** |
| 首字节 `0xff`，error code `0x6a04`(1130) | 端口可达 + 服务在跑，但来源 IP 被 host ACL 拒（见 kb#495） |
| 连接超时 / RST | 端口 filtered 或仅内网监听 → 本条不成立 |
| nmap 报 `mysql` 但 socket 读不到 `0x0a` | nmap 版本探测误报或中间层干扰，以原始字节为准 |

---

## 6. 常见失败原因（都是踩过的坑）

1. **先发了字节再去读**。MySQL greeting 是 server-first，先发 `\x00\x00\x00\x00` 或任何 auth 包会被服务端当作客户端响应，握手流程错乱。**只 recv 不 send**。
2. **走 HTTP 代理**。mitmproxy/mihomo 的 `CONNECT` 200 与 SOCKS5 握手成功都是「提前回成功」，不能当连通证据；裸 TCP 必须直连（见 kb#28726、kb#219）。
3. **只存了前 N 字节就归档**。本例存档 hex 只有 80 字节，而包头声明总长 90 字节 —— 结果 `salt2` 被截断、`auth_plugin` 只剩 `mysql_native` 前缀。**归档时必须比对 `payload_len + 4 == 实际长度`**，否则字段会错位。
4. **salt1 偏移算错**。salt1 是 `connection_id` 之后的 **8 字节**；把 conn_id 的 4 字节一起吞进去会得到 12 字节的「salt1」，后续字段全部错位。按 §3 表格逐字段推进，不要用固定偏移硬读。
5. **把 1130 当端口关闭**。`0xff 0x6a 0x04` 是 SQL 层 host 鉴权拒绝，说明端口和服务都活着。
6. **把 nmap 的 `MariaDB 11.8.9` 直接当结论**。nmap 的 service probe 有猜测成分，必须用 greeting 原文交叉确认版本后缀（`-log` 这类信息 nmap 不会给你）。
7. **用 curl 打 3306**。HTTP 解析器会报协议错误；需要 curl 时加 `--http0.9` 并只看原始字节，但更推荐 socket。

---

## 7. 影响边界

**已证明**：该主机 3306 对任意公网来源开放，零凭据可读精确版本（11.8.9-MariaDB-log）、连接 ID、capability、认证插件（mysql_native_password）与 salt；同主机 WHM/cPanel 管理面不可达，3306 是唯一可达的数据库/管理面。

**未证明**：没有任何有效凭据；未登录；未执行 `SHOW DATABASES` / `SHOW TABLES`；不知道库中是否有业务数据。**不能**把本条写成「数据库被拿下」。

**为什么仍值得跟进**：同一 IP 上同时承载站点（LiteSpeed，80/443）与 FTP（21），共享主机场景下「FTP 用户 = 主机面板账户 = 站点根目录可写」是常见配置；一旦数据库存在弱口令或跨面口令复用，可直接读站点数据甚至 `SELECT ... INTO OUTFILE` 落文件。因此本条是「凭据验证的公开入口」的定性，而不是终点。

**旁路面（同主机，未纳入本条验证）**：21/tcp 为 ProFTPD 系且支持 AUTH TLS；65002/tcp 为 OpenSSH 9.9（publickey,password 可用）。三条凭据面并存，建议按同一批主机账户口令统一评估。

---

## 8. 附：完整解析脚本

落盘文件名 `mariadb_greeting_parse.py`，可直接运行：

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
MariaDB / MySQL 3306 零凭据读取并解析初始握手包（greeting）。

用法：
  python3 mariadb_greeting_parse.py <host> [port]        # 现场抓包并解析
  python3 mariadb_greeting_parse.py --hex <hexstring>    # 离线解析已存档的包
"""
import socket
import struct
import sys

CAP_BITS = [
    (0x00000001, "CLIENT_LONG_PASSWORD"),
    (0x00000004, "CLIENT_LONG_FLAG"),
    (0x00000008, "CLIENT_CONNECT_WITH_DB"),
    (0x00000200, "CLIENT_PROTOCOL_41"),
    (0x00000800, "CLIENT_SSL"),
    (0x00008000, "CLIENT_SECURE_CONNECTION"),
    (0x00080000, "CLIENT_PLUGIN_AUTH"),
    (0x00100000, "CLIENT_CONNECT_ATTRS"),
    (0x00200000, "CLIENT_PLUGIN_AUTH_LENENC_CLIENT_DATA"),
    (0x01000000, "CLIENT_DEPRECATE_EOF"),
]


def fetch_greeting(host, port, timeout=8.0):
    """连上就读，不发送任何字节。返回 (raw, declared_total_len, seq)。"""
    s = socket.create_connection((host, port), timeout=timeout)
    s.settimeout(timeout)
    hdr = b""
    while len(hdr) < 4:
        chunk = s.recv(4 - len(hdr))
        if not chunk:
            break
        hdr += chunk
    if len(hdr) < 4:
        s.close()
        raise RuntimeError("short header: %r" % hdr)
    payload_len = hdr[0] | (hdr[1] << 8) | (hdr[2] << 16)
    seq = hdr[3]
    buf = b""
    while len(buf) < payload_len:
        chunk = s.recv(payload_len - len(buf))
        if not chunk:
            break
        buf += chunk
    s.close()
    return hdr + buf, payload_len + 4, seq


def parse(raw):
    out = {}
    payload_len = raw[0] | (raw[1] << 8) | (raw[2] << 16)
    out["seq"] = raw[3]
    out["declared_payload_len"] = payload_len
    out["declared_total_len"] = payload_len + 4
    out["captured_len"] = len(raw)
    out["truncated"] = len(raw) < payload_len + 4
    b = raw[4:]
    i = 0

    out["protocol"] = b[i]; i += 1
    j = b.find(b"\x00", i)
    if j < 0:
        j = len(b)
    out["server_version"] = b[i:j].decode("utf-8", "replace")
    i = j + 1

    if i + 4 <= len(b):
        out["connection_id"] = struct.unpack("<I", b[i:i + 4])[0]
        i += 4
    if i + 8 <= len(b):
        out["salt1"] = b[i:i + 8].hex(); i += 8
    else:
        out["salt1"] = b[i:].hex(); out["salt1_short"] = True; i = len(b)
    if i < len(b):
        out["filler"] = b[i]; i += 1

    def u16(pos):
        return struct.unpack("<H", b[pos:pos + 2])[0] if pos + 2 <= len(b) else None

    cap_low = u16(i); i += 2
    if i < len(b):
        out["charset"] = b[i]; i += 1
    if i + 2 <= len(b):
        out["status_flags"] = struct.unpack("<H", b[i:i + 2])[0]; i += 2
    cap_high = u16(i); i += 2
    if cap_low is not None and cap_high is not None:
        out["capabilities"] = (cap_high << 16) | cap_low
    if i < len(b):
        out["auth_plugin_data_len"] = b[i]; i += 1
    i += 10  # reserved

    aplen = out.get("auth_plugin_data_len") or 0
    salt2_len = max(13, aplen - 8) if aplen else 13
    end = min(i + salt2_len, len(b))
    out["salt2"] = b[i:end].hex()
    i = end
    j = b.find(b"\x00", i)
    if j < 0:
        j = len(b)
    out["auth_plugin"] = b[i:j].decode("utf-8", "replace")
    caps = out.get("capabilities")
    out["caps_decoded"] = [n for bit, n in CAP_BITS if caps and (caps & bit)]
    return out


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 1
    if args[0] == "--hex":
        raw = bytes.fromhex("".join(args[1:]))
    else:
        host = args[0]
        port = int(args[1]) if len(args) > 1 else 3306
        raw, total, seq = fetch_greeting(host, port)
        print("[*] %s:%s 收到 %d 字节（声明总长 %d，seq=%d），未发送任何认证字节"
              % (host, port, len(raw), total, seq))
        print("[*] raw hex = %s" % raw.hex())
    p = parse(raw)
    for k in ("protocol", "server_version", "connection_id", "salt1", "salt2",
              "charset", "status_flags", "capabilities", "auth_plugin_data_len",
              "auth_plugin", "declared_total_len", "captured_len", "truncated"):
        if k in p:
            print("    %-22s %s" % (k + ":", p[k]))
    if p.get("protocol") == 10 and p.get("server_version"):
        print("[+] 暴露面成立：零凭据读到版本/连接ID/认证插件/salt")
        if p.get("truncated"):
            print("[i] 存档包被截断，salt2/auth_plugin 可能不完整")
    else:
        print("[-] 非 MySQL greeting（首字节 0xff = ERR/1130，端口可达但被 ACL 拒）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
```

---

## 9. 后续动作（按优先级）

1. **确认数据库与站点是否同一实例**：用站点侧泄露的配置（如 phpMyAdmin/配置文件泄露）交叉比对，不要凭「同 IP」就推定。
2. **口令面**：若要验证，严格按 kb#1183 的纪律执行 —— 先做三态基线（root/错口令、随机假用户、root/空口令）确认 1045 + 回显出口 IP（无 ACL），再在任务限定的次数/时长内收手，逐发落盘。
3. **主机账户复用**：21/FTP、65002/SSH 与站点面板账户通常是同一套口令，任一面命中即横向到其余面。