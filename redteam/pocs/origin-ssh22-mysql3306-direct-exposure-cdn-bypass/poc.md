# Cloudflare 前置站源站直连：22 / 3306 暴露面与认证面取证

## 0. 一句话
Cloudflare 只代理 80/443。确权源站 IP 后，22（SSH）与 3306（MariaDB/MySQL）常直接对公网监听，完全绕过 CF 的 WAF/Bot/Access。本条给出一套「先判端口是否真开 → 再判认证面形态 → 最后判是否值得继续」的取证流程；核心是**不要把 MySQL 的 `Host ... is not allowed`（1130）误判为端口关闭**，也不要只用一个出口就下「白名单」结论。

## 1. 前置条件
- 已确权源站 IP（FOFA `cert="<域名>"`、证书 SAN 比对、DNS 历史；确认不在 Cloudflare 段）。
- 任意可出网 Linux（bash `/dev/tcp` 即可，无需 nmap/nc）。
- 零凭据；**只读 banner，弱凭据验证须在授权约束内**（≤50 次/入口、≤5 分钟，禁止字典与 DoS）。

## 2. SSH 22：banner + 认证面

```bash
IP=<ORIGIN_IP>
timeout 6 bash -c "exec 3<>/dev/tcp/$IP/22; dd bs=1 count=80 <&3 2>/dev/null"; echo
# 期望：SSH-2.0-OpenSSH_9.2p1 Debian-2+deb12u10
```

判 banner = TCP 建连成功 + SSH 真实在听；banner 内的发行版/补丁级别即版本指纹。

```python
import socket, paramiko
t = paramiko.Transport(socket.create_connection((IP, 22), timeout=8)); t.start_client(timeout=8)
print(t.remote_version)
try:
    t.auth_none('root')
except paramiko.BadAuthenticationType as e:
    print('allowed_types =', e.allowed_types)   # ['publickey','password'] ⇒ root 存在且开了口令认证
except paramiko.AuthenticationException:
    print('none-auth rejected')
```
- `BadAuthenticationType(allowed_types=[...])` = **用户名存在**（否则通常统一 `AuthenticationException`），且直接暴露允许的认证方式。
- 出现 `password` 即意味着**在线口令尝试面成立**（是否值得打看下面的节流特征）。

### 弱凭据验证（授权内，≤50 发）
每次新建 TCP + Transport，单连 5s 超时，每用户失败 3 次即停，逐发记录耗时：

| n | 凭据 | 结果 | 累计耗时 |
|---|---|---|---|
| 1 | root:'' | AUTH_FAIL | 0.0s |
| 2 | root:root | AUTH_FAIL | 1.7s |
| 3 | root:123456 | AUTH_FAIL | 7.1s |
| 4 | admin:admin | AUTH_FAIL | 12.3s |
| 5 | admin:123456 | AUTH_FAIL | 16.7s |
| 6 | admin:<site> | AUTH_FAIL | 20.9s |
| 7 | deploy:deploy | AUTH_FAIL | 25.1s |
| 8 | deploy:123456 | AUTH_FAIL | 31.4s |
| 9 | www-data:www-data | AUTH_FAIL | 35.5s |
| 10 | git:git | AUTH_FAIL | 40.3s |
| 11 | ubuntu:ubuntu | AUTH_FAIL | 44.0s |

判据：
- **11/11 普通 `AuthenticationException`**（非「Too many attempts」/ 非连接被 RST）= 口令错误，服务正常。
- 单次往返从 1.7s 线性升到 5.0s、但**无账号锁定、无 IP 封禁** ⇒ 存在递增延迟节流，缺少账号级锁定，口令尝试面长期存在（但吞吐极低，实际可利用性有限）。

## 3. MySQL/MariaDB 3306：三层判据

```bash
# 3.1 单出口基线（必须主动推 4 字节，否则部分代理/中间层不转发服务端首包）
timeout 6 bash -c "exec 3<>/dev/tcp/$IP/3306; printf '\x00\x00\x00\x00' >&3; dd bs=1 count=120 <&3 2>/dev/null" | xxd
```
两种合法回显：
- **握手包**：首字节 `0x0a`，后跟 server_version（`5.7.44-log` / `8.0.35` / `10.x.x-MariaDB`）→ 直接进入认证阶段。
- **错误包**：`0xff` + error_code `0x6a04`(=1130) + `Host '<ip或PTR>' is not allowed to connect to this MySQL server`
  → **端口可达 + MySQL 真实存在**，只是来源 IP 不在授权列表。这不是网络层封禁。

```bash
# 3.2 多出口轮换（把「单出口被拒」升级为「授权域锁死」的唯一方法）
# 对代理池每个节点：CONNECT <IP>:3306 → 推 b'\x00\x00\x00\x00' → 读 300B
# 统计首字节：0x0a = 握手（可打）；0xff 0x6a 0x04 = 1130（被 host ACL 拒）
```
实测形态：**40 个互异公网出口（美/巴/墨/以/泰/卢/南非/波兰等住宅与移动网段）40/40 全部 1130，0 个取得握手包**。
错误文本对内网外大量来源做了 **PTR 反解**（`host81-133-83-243.in-addr.btopenworld.com`、`n122-108-35-218.adl1.sa.optusnet.com.au` 等）⇒ **未开 `skip-name-resolve`**，授权域实际锁在 `localhost`/`127.0.0.1` 或极窄内网段。

判据：40 个不同 ASN/地域出口全部同态拒绝 ⇒ 该端口是**暴露面而非可用口令入口**，公网维度已穷尽，不必再投口令字典。

## 4. 工具链边界（可复现，重要）
平台 HTTP CONNECT 代理**不转发 server-first 协议**：
- `CONNECT <IP>:22` → `200 Connection Established` 后 recv **恒超时**，paramiko 报 `Error reading SSH protocol banner`。
- 同代理 `CONNECT <IP>:443` → TLSv1.3 正常；`:80` → 301 正常。
- 结论：**SSH 探测必须走平台自身直连出口**；MySQL 经代理仅能取到 host 拒绝包。
- 反过来，若只用代理探测，会把「22 开着」误判成「22 不通」——这是本条最重要的假阴性来源。

## 5. 判据速查
| 观测 | 结论 |
|---|---|
| 22 返回 `SSH-2.0-*` banner | SSH 对公网开放，可做版本指纹/授权内弱凭据验证 |
| `auth_none` 回 `allowed_types` 含 `password` | 目标用户名存在 + 口令认证开启 |
| 11 发全 `AuthenticationException` + 耗时递增、无锁定 | 口令错误；有递增延迟节流，缺账号级锁定 |
| 3306 回 `0x0a` 握手 | MySQL 开放且可认证 |
| 3306 回 `0xff 0x6a 0x04` + `Host ... not allowed` | 端口可达，来源 IP 未授权（不是端口关闭） |
| N 个互异出口全 1130、零握手包 | 授权域锁死本机/窄内网 → 暴露面，非口令入口 |
| 同 IP 80/443 正常 | 扫描出口与目标路径正常，排除本地网络误报 |

## 6. 常见失败原因
1. **拿 CF 边缘 IP 扫**：只看到 80/443，永远看不到 22/3306。必须先确权源站。
2. **把 1130 当端口关闭**：这是 SQL 层 host 鉴权拒绝，恰恰证明服务在跑。
3. **只测一个出口**：A 出口被拒不代表 B 出口也被拒；≥3 个出口才能区分「白名单」与「假开」。
4. **不推 4 字节包体**：部分代理/中间层不转发服务端首包 → 假超时。
5. **用 curl 打 3306**：HTTP 解析器会报协议错误；用 `dd`/`xxd` 或 mysql 客户端（必要时 `--http0.9`）。
6. **用 nmap 单次 `filtered` 下结论**：云防火墙/本机防火墙可能只丢 SYN；用 `/dev/tcp` 多次串行 + 空间测绘交叉。
7. **直接上口令字典**：违反授权约束，且本站这种递增延迟会让耗时爆炸。

## 7. 影响边界
- 已证明：22/3306 为绕过 CF 的独立信道；SSH root 存在且开口令认证、无账号锁定；3306 授权域锁死本机/窄内网。
- 未证明：没有任何有效凭据、未登录、未读取任何数据库内容；3306 对全部测试出口均为 1130。
- 后续价值：若从其它渠道（源码泄露/配置泄露/内网立足点）拿到 SSH 或 DB 凭据，这两条是绕过 CF 的直达入口。