# 3306 暴露面定性：1045 vs 1130 双向差分

## 1. 为什么需要这条判据
「3306 端口 open」和「3306 对任意来源可用」是两件事。很多站群/共享主机在 SQL 层做了 host 白名单，
外部只能拿到 `1130 Host is not allowed` —— 端口活着但等于关着。只有拿到 `1045 Access denied`
才能证明**来源地址已通过 ACL**，后续的口令验证面才成立。

## 2. 前置
- 目标 3306/TCP 公网可达；
- **裸 TCP 直连**（不能用 HTTP 代理；mitm 的 CONNECT 200 是提前回成功，会给出假连通）；
- 零凭据；本步骤只做两次失败认证，不投字典。

## 3. 步骤
```bash
IP=<target_ip>

# ① greeting（只收不发）—— 版本 + salt，零凭据
python3 mariadb_greeting_parse.py $IP 3306
#   见 kb#mariadb-3306-greeting-unauth-info-expose 的脚本

# ② ACL 差分：两次假凭据认证
python3 - <<'PY'
import socket, struct
def probe(ip, port=3306, user=b'zz_probe_x', pwd=b'zz_wrong_pwd'):
    s=socket.create_connection((ip,port),timeout=8); s.settimeout(8)
    hdr=s.recv(4); n=hdr[0]|hdr[1]<<8|hdr[2]<<16; s.recv(n)       # 吃掉 greeting
    caps=0x0000a28d|0x00008000|0x00080000
    payload=(struct.pack('<I',caps)+struct.pack('<I',16777216)+b'\x21'
             +b'\x00'*23+user+b'\x00'+bytes([len(pwd)])+pwd)
    s.sendall(struct.pack('<I',len(payload))[0:3]+b'\x01'+payload)
    r=s.recv(4); n=r[0]|r[1]<<8|r[2]<<16
    body=b''
    while len(body)<n:
        c=s.recv(n-len(body))
        if not c: break
        body+=c
    s.close()
    if body[:1]==b'\xff':
        code=struct.unpack('<H',body[1:3])[0]
        return code, body[3:].decode('utf-8','replace')
    return 0, body[:64]
print(probe('<IP>'))
PY
```

## 4. 判据
| 回显 | 含义 | 结论 |
|---|---|---|
| ERR **1045** `Access denied for user ...` | 来源 IP 已通过 host ACL，只差口令 | 暴露面成立，可进入在线口令验证评估（纪律见 kb#1183） |
| ERR **1130** `Host 'x.x.x.x' is not allowed` | 有源 IP 白名单 | 本条不成立，收手，别再试口令 |
| ERR 1203 / 1129 | 连接数/主机被限流封禁 | 先退避，别把封禁误判成 ACL |
| 超时 / RST | 端口 filtered 或仅内网监听 | 不成立 |
| 首字节非 0xff 且能继续 | 握手被接受（不应出现在假口令场景） | 复核是否漏了 auth 插件字段 |

判据三连：**greeting 给出 `protocol=10` + 版本 + salt**（server-first，零凭据）；
**1045 而非 1130**（无源 ACL）；**同 IP 多次 1045 无封禁迹象**（认证层无速率限制，另见 kb#1183）。

## 5. 常见失败原因
1. 先发字节再读 → 握手错乱，必须只 recv 不 send 拿 greeting。
2. 走代理 → 假连通 / 假 1130。
3. 用 mysql 客户端连 → 默认会协商 TLS/压缩，包结构不同，判据不如原始 socket 干净。
4. 把 1130 当「端口关闭」→ 恰恰相反，服务活着。
5. 只做一次假认证就下结论 → 可能命中限流封禁（1203），须做两发对照。

## 6. 边界
- 本条只证明「认证层对任意来源可达 + 可读版本/salt」。
- 不做口令爆破；未取得任何库表权限。salt 只对 `mysql_native_password` 的离线挑战响应有意义，
  在无有效用户名时价值有限，不要夸大成「可直接破解」。