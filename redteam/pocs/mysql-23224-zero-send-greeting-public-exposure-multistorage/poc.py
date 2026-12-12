# 高位非标准端口 MySQL 公网暴露：零发送被动取证

> 核心：MySQL 服务端在**认证之前**就主动推送 Handshake v10。所以「建连 + recv」就够了。
> 全程不发送任何字节 ⇒ 零凭据、零认证尝试、零口令失败日志，取证动作不可被目标记为爆破。

## 0. 前置条件

- 能出网；目标 `<IP>:<PORT>` TCP 可达。
- 直连（裸 TCP，不走 HTTP 代理）。平台/企业代理对高位端口常返回 CONNECT 502 或 TLS EOF → 假阴性。
- 目标端口**不一定是 3306**：实测见过的 MySQL 暴露端口有 `3306`、`33066`、`23224`。先做全端口扫描。
- 不要预设「高位端口 = 一定是 Web」。

## 1. 全端口扫描（不要只打默认端口）

```python
# fullscan.py —— asyncio 全连接 1-65535，区分 open / refused / filtered
import asyncio, socket, time, json
HOST = "<IP>"
TIMEOUT = 1.5      # 跨洋链路建议 1.5~2s
CONC = 500
OUT = "scan_results.jsonl"
stats = {"open": 0, "refused": 0, "filtered": 0, "other": 0}
found = []

async def one(port, sem, loop):
    async with sem:
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.setblocking(False)
        t = time.time()
        try:
            await asyncio.wait_for(loop.sock_connect(s, (HOST, port)), TIMEOUT)
            return (port, "open", round((time.time() - t) * 1000, 1))
        except asyncio.TimeoutError:
            return (port, "filtered", TIMEOUT * 1000)
        except OSError as e:
            if e.errno in (111, 101, 10061):     # RST = 端口确定关着
                return (port, "refused", round((time.time() - t) * 1000, 1))
            return (port, f"err{e.errno}", round((time.time() - t) * 1000, 1))
        finally:
            try: s.close()
            except Exception: pass

async def main():
    loop = asyncio.get_running_loop()
    sem = asyncio.Semaphore(CONC)
    t0 = time.time()
    tasks = [asyncio.create_task(one(p, sem, loop)) for p in range(1, 65536)]
    f = open(OUT, "w", encoding="utf-8")
    done = 0
    for fut in asyncio.as_completed(tasks):
        port, st, dt = await fut
        done += 1
        stats[st if st in stats else "other"] += 1
        if st != "filtered":
            found.append({"port": port, "state": st, "ms": dt})
            f.write(json.dumps({"port": port, "state": st, "ms": dt}) + "\n"); f.flush()
        if done % 5000 == 0:
            print(f"progress {done}/65535 elapsed={time.time()-t0:.0f}s stats={stats}", flush=True)
    f.close()
    print("DONE", stats)
    print("NON-FILTERED:", json.dumps(sorted(found, key=lambda x: x["port"])))

asyncio.run(main())
```

判读要点：
- `filtered` 占绝大多数是**正常的**（中间设备对未开放端口静默丢包）；只有 `open` 与 `refused` 有信息量。
- `refused` 要复核一次（同端口再连 1 次），排除瞬时抖动。
- 记 RTT：开放端口 RTT 应与同机 80/443 同量级；只有异常小的 RTT 才怀疑是拦截设备伪造的握手成功。
- 用第二个扫描器（naabu/nmap）交叉复核，单工具结论不下判断。

## 2. 零发送读 greeting（核心一步）

```python
#!/usr/bin/env python3
# 用法: python3 mysql_passive_probe.py <host> <port> [timeout]
import socket, struct, sys

HOST = sys.argv[1]
PORT = int(sys.argv[2])
TIMEOUT = float(sys.argv[3]) if len(sys.argv) > 3 else 8.0

s = socket.create_connection((HOST, PORT), TIMEOUT)
s.settimeout(TIMEOUT)
try:
    g = s.recv(2048)          # 关键：完全不发数据，等服务端主动下发 greeting
finally:
    s.close()

print('BANNER_BYTES', len(g))
print(repr(g))

if not g:
    print('EMPTY: 端口通但服务端不主动说话（HTTP/Redis 等）→ 不是 MySQL greeting 面')
    sys.exit(0)

plen = g[0] | (g[1] << 8) | (g[2] << 16)
seq = g[3]
if plen + 4 != len(g) or seq != 0 or g[4] != 10:
    print('NOT_MYSQL: (plen=%d seq=%d proto=%d)' % (plen, seq, g[4]))
    sys.exit(0)

p = 5
e = g.index(b'\x00', p)
ver = g[p:e].decode('utf-8', 'replace'); p = e + 1
conn_id = struct.unpack('<I', g[p:p+4])[0]; p += 4
salt1 = g[p:p+8]; p += 8
p += 1                                        # filler 0x00
caps_low = struct.unpack('<H', g[p:p+2])[0]; p += 2
charset = g[p]; p += 1
status = struct.unpack('<H', g[p:p+2])[0]; p += 2
caps_high = struct.unpack('<H', g[p:p+2])[0]; p += 2
caps = caps_low | (caps_high << 16)
auth_len = g[p]; p += 1
p += 10                                       # reserved
salt2_len = max(13, auth_len - 8)
salt2 = g[p:p+salt2_len]; p += salt2_len
plugin = g[p:].split(b'\x00')[0].decode('utf-8', 'replace')

print('proto=10 ver=%s conn_id=%d' % (ver, conn_id))
print('charset=0x%02x status=0x%04x caps=0x%08x' % (charset, status, caps))
print('CLIENT_SSL=%s (支持但非强制，握手包在 TLS 之前就下发)' % bool(caps & 0x0800))
print('auth_plugin=%s salt_len=%d' % (plugin or '(none)', len(salt1) + len(salt2)))
```

## 3. 判据（必须同时成立）

| # | 判据 | 成立表现 |
|---|---|---|
| 1 | 包完整性 | `plen + 4 == len(g)`，包长 74 + 4 字节头 = **78** 字节（v10 常见形态） |
| 2 | 序号/协议 | `seq == 0`、`g[4] == 10`（Handshake v10） |
| 3 | 版本字符串 | `server_version` 明文可读，如 `8.0.32` |
| 4 | 认证插件 | auth_plugin 可见（`mysql_native_password` / `caching_sha2_password`） |
| 5 | 活性 | **连打 3 次 conn_id 递增**（本例 1794989 → 1794992 → 1794993）⇒ 真实运行中的服务端，不是静态 banner/蜜罐 |
| 6 | 非 HTTP | `curl -i http://<IP>:<PORT>/` → `curl: (1) Received HTTP/0.9 when not allowed` |
| 7 | 交叉确认 | `nmap -Pn -n -sV -p <PORT> <IP>` → `<PORT>/tcp open mysql MySQL 8.0.32` |

样张（78 字节，conn_id / salt 每次不同，属于随机/递增字段，不敏感）：

```
b'J\x00\x00\x00\n8.0.32\x00\xadc\x1b\x00i}\x16x_PL_\x00\xff\xff\xff\x02\x00\xff\xdf
  \x15\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00V:\x19k\x0ewco%u%\x16\x00
  mysql_native_password\x00'
```

## 4. 结论能写到哪一步（边界）

**能证明**：
- 数据库原生协议直接暴露在公网，任何扫描器/僵尸网络都能识别版本；
- 无前置访问控制（否则不会有 greeting），无 TLS 强制（greeting 明文先发）；
- 认证插件形态已知：`mysql_native_password` 的挑战-响应可被抓包后离线字典比对（`SHA1(SHA1(pw))`），比 `caching_sha2_password` 更利于离线验证；
- 为同机/同任务已收集到的口令候选提供了新的落点。

**不能证明**：
- 不能声称"数据库已可访问"——没有 AUTH、没有库名/表名/数据；
- 不能凭版本号直接宣称某个 CVE 可利用（补丁级别未知）；
- 因此严重度按暴露面定 low/medium，取证边界必须在报告里写清。

**升级路径**：若确实要用已确认的目标字面量口令表做验证，只做**单次** AUTH 并立即停止；命中才升级为 high 并另报。"有无来源 ACL"的判据是发一次假账号：`1045 Access denied` = 已过 ACL（暴露面成立）、`1130 Host ... is not allowed` = 存在 IP 白名单（降级，见 kb#28820 / kb#495）。

## 5. 常见失败原因 / 假阴性

1. **走了 HTTP 代理**：高位端口 CONNECT 常 502 或后端 EOF → 换 `--noproxy '*'` 直连；SOCKS 的"连接成功"也不作数，必须看到真实协议字节（见 kb#219）。
2. **只扫了 3306/3307**：本类暴露大量出现在 4433 / 7080 / 23224 / 33066 等高位端口，必须全端口扫。
3. **目标不是 MySQL**：recv 得到 HTTP 响应头、Redis 的 `+OK`/`-NOAUTH`、SSH 的 `SSH-2.0-` 都不是；按首包形态分流。
4. **收到 1130 而不是 greeting**：存在 host 级白名单，结论要降级为"对特定网段开放"。
5. **greeting 在但连打 conn_id 不变**：可疑静态指纹伪造/蜜罐，需降低置信度并用 nmap 与业务侧交叉验证。
6. **recv 超时零字节**：可能中间 ACL 放通了 TCP 但不转发，或服务端延迟大；加大 timeout 重试 2 次再定论。

## 6. 同机多存储同时暴露的模式（值得顺手记录）

本实例所在主机同期暴露：`4433`（自托管密码库，自助注册开放）、`6379`（Redis，已确认强制鉴权）、`23224`（MySQL，本条）。一台业务源站同时对外暴露"密码库 + 缓存 + 关系库"，等于把凭据仓、会话/队列、业务数据三处落点一起摆到公网——报告里应作为整体暴露面陈述，而不是三条孤立 low。

## 7. 关联条目

- kb#29244：非默认端口 33066 MySQL 8.0.46 暴露（含发 HandshakeResponse 判 1045/1130 的写法）
- kb#28820：MySQL/MariaDB 公网 3306 的 1045 vs 1130 源 IP ACL 双向差分
- kb#28734：MariaDB greeting 零凭据解析脚本（同型手法，MariaDB 11.x）
- kb#1183：公网 MySQL 认证层无来源 ACL → 在线口令验证面