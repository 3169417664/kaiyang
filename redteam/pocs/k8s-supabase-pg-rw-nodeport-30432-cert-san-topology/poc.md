# K8s PostgreSQL 读写主端点 NodePort 公网暴露 + TLS 证书泄露内部拓扑

## 一句话结论

一台承载多租户业务库的 K8s PostgreSQL 集群读写主端点（Service `supabase-pg-rw.supabase-db`）被 NodePort 映射到公网 `host:30432`，任何互联网主机可发起 PostgreSQL 认证交互。TLS 自签证书的 subject/SAN 把 `supabase-pg-rw`、`supabase-pg-ro`、`supabase-pg-r` 三套 `.svc` / `.svc.cluster.local` 内部 FQDN 明文暴露，等于给内网横向提供精确锚点。认证为 SASL SCRAM-SHA-256（非 trust/md5/cleartext），零口令无法进入任何库；若口令泄露或复用，则可直取全部租户库。

## 前置条件

- 能访问公网 `host:30432`（零凭据）。
- 本地有 python3（只用标准库 `socket` / `ssl` / `struct`，无需 psql）。
- 必须直连：`unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY`。本类探测为原始 TCP，不走 HTTP 代理。
- 只做协议指纹：**不发 password 字段、不执行任何 SQL、不枚举用户/库**。

## 步骤

### S0 确认 DNS 指向与端口开放

```bash
getent ahostsv4 db.<domain>        # 例：db.codex55.lol → 144.91.77.245
python3 - <<'PY'
import socket
s=socket.create_connection(("144.91.77.245",30432),timeout=8)
print("tcp ok", s.getpeername())
PY
```

判据：唯一 A 记录 + TCP 建连成功（不是 CDN 的 443）。

### S1 SSLRequest：判断服务端是否支持 TLS

PostgreSQL SSLRequest 报文 = 4 字节长度 `00 00 00 08` + 4 字节 code `04 D2 16 2F`（80877103）。

```python
import socket, ssl, struct

HOST = "db.<domain>"
PORT = 30432

s = socket.create_connection((HOST, PORT), timeout=8)
s.sendall(bytes.fromhex("0000000804d2162f"))   # SSLRequest
print("[sslrequest_reply]", s.recv(1))          # b'S' = 支持 TLS；b'N' = 不支持

ctx = ssl._create_unverified_context()
tls = ctx.wrap_socket(s, server_hostname=HOST)
print("[tls]", tls.version(), tls.cipher()[0])
open("pg.der", "wb").write(tls.getpeercert(binary_form=True))
```

取证书：

```bash
openssl x509 -inform DER -in pg.der -text -noout | sed -n '/Subject:/p;/Issuer:/p;/Subject Alternative Name/,+2p'
```

### S2 StartupMessage v3.0（不带 password）判断认证强度

```python
params = (b"user\x00probe\x00"
          b"database\x00probe\x00"
          b"application_name\x00fp_probe\x00"
          b"client_encoding\x00UTF8\x00\x00")
msg = struct.pack("!II", 4 + 4 + len(params), 196608) + params
tls.sendall(msg)

hdr = tls.recv(5)
print("[backend_msg_type]", hdr[0:1], "[len]", struct.unpack("!I", hdr[1:5])[0])
body = tls.recv(64)
print("[auth_request_code]", struct.unpack("!I", body[0:4])[0])   # 10 = SASL
print("[sasl_mechanisms]", body[4:].split(b"\x00"))
```

判据：

| 回显 | 含义 |
|---|---|
| `type=R`，`auth_request_code=10`，机制含 `SCRAM-SHA-256`/`SCRAM-SHA-256-PLUS` | 强口令认证，零口令无法入内（本条定性） |
| `type=R`，`auth_request_code=0` | `AuthenticationOk` = trust，**立即按未授权数据库访问处置**（不执行 SQL，先停手取证） |
| 返回 `ErrorResponse`（如 `no pg_hba.conf entry`） | 有来源 ACL 拒绝；「可交互认证」判断需降级 |
| TLS 握手失败 | 先确认 SSLRequest 回的是 `'S'` 而非 `'N'`；SNI/`server_hostname` 必须填目标域名 |

### S3 证书归属与内部拓扑判读

```bash
openssl x509 -inform DER -in pg.der -noout -subject -issuer -dates -ext subjectAltName
```

命中形态（本实例）：

```
subject=CN=supabase-pg-rw
issuer=OU=supabase-db, CN=supabase-pg
X509v3 Subject Alternative Name:
    DNS:supabase-pg-r, DNS:supabase-pg-r.supabase-db, DNS:supabase-pg-r.supabase-db.svc,
    DNS:supabase-pg-r.supabase-db.svc.cluster.local,
    DNS:supabase-pg-ro, ...supabase-pg-ro.supabase-db.svc.cluster.local,
    DNS:supabase-pg-rw, DNS:supabase-pg-rw.supabase-db,
    DNS:supabase-pg-rw.supabase-db.svc, DNS:supabase-pg-rw.supabase-db.svc.cluster.local
```

判据：subject 的 Service 名与部署配置里的 `database.host` 逐字一致；SAN 同时出现 `-rw`/`-ro`/`-r` 与 `.svc`/`.svc.cluster.local` → 同一 K8s 命名空间的多副本拓扑从公网完全可读。

## 判据汇总（全绿才算命中）

1. DNS 指向独立宿主 IP，TCP 端口对公网开放；
2. SSLRequest 返回单字节 `'S'`；
3. TLS 握手成功，证书 subject/SAN 含目标 K8s Service 名与 `.svc.cluster.local`；
4. StartupMessage 返回 `R` + `auth_request_code=10`（SCRAM），不是 `code=0`/trust；
5. 证书中的 Service 名与配置面 `database.host` 一致（证明是同一 Service）。

## 失败时的常见原因

| 现象 | 原因 / 处置 |
|---|---|
| TCP 超时/拒绝 | 端口被防火墙过滤，或只对集群内开放；换 IPv4/IPv6 出口重试 |
| SSLRequest 回 `'N'` | 服务端未开 TLS；可继续用明文 StartupMessage 判认证，定性改为「明文 PG 暴露」 |
| TLS 握手 `UNEXPECTED_EOF` | SNI 不对或中间设备拦截；`server_hostname` 必须为证书中的域名 |
| 返回 `ErrorResponse` 而非 `R` | `pg_hba.conf` 按来源拒绝；记录原文，不能据此判定可交互认证 |
| `auth_request_code=0` | 是 trust/无口令，风险升级为未授权数据库访问；立即停手并只做只读取证 |
| `recv` 只读到部分字节 | PostgreSQL 消息可能分片；按长度字段循环读满再解析 |

## 影响与边界

- **暴露面**：承载约 200 个业务库的多租户 PG 读写主端点直接对公网开放；口令一旦泄露/复用即可直取全部租户库，无需任何前置立足点。
- **拓扑泄露**：自签证书把 `.svc`/`.svc.cluster.local` 内部 FQDN 与 `-rw`/`-ro`/`-r` 三个 Service 名明文暴露，为内网横向提供精确锚点。
- **本轮边界**：零口令、零 SQL、未枚举 user/db，故无数据读取证据；本条只作暴露面与内部拓扑泄露结论，不升级为数据泄露。
- 若同集群存在部署编排/配置面，可用 `database.host` 与该 Service 名比对，确认是否为同一实例；不要把「同名」直接等同于「可凭零口令进入」。

## 与既有条目的关系

通用 PostgreSQL 端口公网暴露的探测方法见 kb#858（`postgres-5432-public-exposure-no-hostssl-no-ratelimit`，5432 明文、pg_hba 未强制 hostssl）。本条差异：NodePort 30432、TLS1.3 自签证书 SAN 泄露 K8s 内部 Service 拓扑、SCRAM-SHA-256 强认证、多租户集群（约 200 库）。先按 kb#858 做端口面，再按本条做证书/认证层定性。