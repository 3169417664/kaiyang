# OpenSSH 7.4p1 源站弱配置取证（口令认证开放 + group1-sha1 / ssh-rsa SHA-1）

目标样本：49.12.4.167:22（某交易所 blog 的真实源站，Hetzner；hosting.partida.io）
包版本：openssh-server-7.4p1-22.el7_9（CentOS/RHEL 7 系）
结果：low —— 弱配置暴露，非可利用漏洞（口令面未命中弱口令；CVE-2018-15473 已由 RHEL 回补）

---

## 0. 前置与铁律

- 目标 22/tcp 可从执行机直达（或经 SSH 可用的通道）；在本方授权范围内。
- 零凭据，全部为只读探测。
- 执行机挂 HTTP/TUN 代理时：nmap/curl 一律 `--noproxy '*'`，裸 socket 直连要确认走的是物理出口；
  否则拿到的可能是代理自己的 banner / TLS 串台，造成全阴性或假阳性。
- 记录探测时间与时区，便于和主机侧日志对照。

## 1. banner / 版本

```bash
python3 - <<'PY'
import socket
s = socket.create_connection(("49.12.4.167", 22), 8)
print(s.recv(256))
PY
# b'SSH-2.0-OpenSSH_7.4\r\n'
```

注意：banner 无发行版后缀，不能只凭 7.4 判 CVE；必须结合包版本（本机 rpm）判断。

## 2. host key 指纹（证明 22 端口属于这台主机）

```bash
ssh-keyscan -T 8 -p 22 49.12.4.167 > /tmp/hk.txt 2>/dev/null
ssh-keygen -lf /tmp/hk.txt -E md5
# 2048 MD5:d5:07:b2:04:a3:59:33:24:15:fc:d7:13:c8:44:54:41 (RSA)
# 256  MD5:8a:18:b0:e5:...                                    (ECDSA)
# 256  MD5:83:0a:8f:12:3a:...                                 (ED25519)

# 若已有该主机上的低权会话，比对实体（关键旁证）：
ssh-keygen -lf /etc/ssh/ssh_host_rsa_key.pub -E md5
# 2048 MD5:d5:07:b2:04:a3:59:33:24:15:fc:d7:13:c8:44:54:41  ← 与网络侧一致
```

指纹一致 = 网络侧 22 端口服务就是这台主机，不是旁路设备/蜜罐。

## 3. 服务端宣称的算法面

```bash
nmap -Pn -n -p22 --script ssh2-enum-algos 49.12.4.167
```

实测输出（节选）：

```
kex_algorithms:
  curve25519-sha256, curve25519-sha256@libssh.org,
  ecdh-sha2-nistp256/384/521, diffie-hellman-group-exchange-sha256,
  diffie-hellman-group-exchange-sha1, diffie-hellman-group14-sha1,
  diffie-hellman-group1-sha1
encryption_algorithms:
  aes256-ctr, chacha20-poly1305@openssh.com, aes256-gcm@openssh.com, ...
mac_algorithms:
  umac-64-etm@openssh.com, hmac-sha1-etm@openssh.com, ...
host_key_algorithms:
  ssh-rsa, ecdsa-sha2-nistp256, ssh-ed25519
```

关注点：`diffie-hellman-group1-sha1`（1024-bit MODP DH，已淘汰）、
`diffie-hellman-group-exchange-sha1`、`diffie-hellman-group14-sha1`、
`hmac-sha1*`、`ssh-rsa`（SHA-1 签名主机密钥）。

⚠ nmap 列表只是「宣称」；必须做第 4 步实际握手才能定性。

## 4. 实际握手：淘汰算法是否可用（核心判据）

```bash
# 4.1 1024-bit group1-sha1
ssh -o KexAlgorithms=diffie-hellman-group1-sha1 \
    -o PreferredAuthentications=none -o PubkeyAuthentication=no \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o LogLevel=DEBUG1 root@49.12.4.167 exit

# 期望关键行：
#   debug1: kex: algorithm: diffie-hellman-group1-sha1
#   root@49.12.4.167: Permission denied (publickey,password).

# 4.2 SHA-1 ssh-rsa 主机密钥
ssh -o HostKeyAlgorithms=ssh-rsa \
    -o PreferredAuthentications=none \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o LogLevel=DEBUG1 root@49.12.4.167 exit

# 期望关键行：
#   debug1: kex: host key algorithm: ssh-rsa
#   ... Permission denied (publickey,password).
```

两条都成功 = 服务端不仅「宣称」支持，而是真的能协商并完成 KEX，
弱算法可直接被降级利用（配合中间人/被动解密场景提高风险）。

## 5. 认证方法面

```bash
ssh -o PreferredAuthentications=none -o BatchMode=yes \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    news@49.12.4.167 exit
# Permission denied (publickey,password).
```

- `publickey,password` = 口令认证对公网开放，且无 keyboard-interactive。
- 实测用户名/时序枚举无分叉，未见防护层（失败计数/封禁）也未见分叉 → 无用户枚举面。

## 6. 排除 CVE-2018-15473（版本误报）

在该主机上（已有低权 shell，uid=news）执行：

```bash
rpm -q --changelog openssh-server | grep -i CVE-2018-15473
# - Fix for CVE-2018-15473 (#1619079)     ← RHEL 已回补

head -c 32 /etc/ssh/ssh_host_rsa_key
# head: cannot open ... Permission denied  ← 低权账号读不到私钥，无横向价值
```

结论：banner 7.4 属版本误报，CVE-2018-15473 不可用；用户名枚举走时序也测不出分叉。

## 7. 定级与交付口径

| 项 | 判定 |
|---|---|
| 弱 KEX `diffie-hellman-group1-sha1` 实际可用 | ✅（1024-bit DH） |
| SHA-1 系 `ssh-rsa` 主机密钥被接受 | ✅ |
| `PasswordAuthentication` 对公网开放 | ✅ |
| 弱口令命中 | ❌（未命中） |
| CVE-2018-15473 用户名枚举 | ❌（RHEL 回补 + 实测无分叉） |
| 综合 | **low：加固缺口 / 弱配置暴露**，不构成可利用漏洞 |

整改建议（给客户的口径）：
1. sshd_config 中 `KexAlgorithms` 收紧到 curve25519-sha256、ecdh-sha2-nistp256/384/521、diffie-hellman-group14-sha256 及以上；
2. `HostKeyAlgorithms` 移除 `ssh-rsa`，改用 rsa-sha2-256/512、ecdsa、ed25519；
3. `MACs` 移除 hmac-sha1*，至少保留 *-etm@openssh.com 的 sha2 系；
4. 若无业务需要，关闭 `PasswordAuthentication` 或加源地址白名单 + fail2ban；
5. 升级到受支持的 OpenSSH 版本（7.4 已 EOL）。

## 8. 复用时最容易踩的坑

- 客户端新（≥8.5）默认删掉 group1-sha1/ssh-rsa：`-o KexAlgorithms=diffie-hellman-group1-sha1` 会报
  `Bad SSH2 KexAlgorithms`，要用 `+` 前缀追加：`-o KexAlgorithms=+diffie-hellman-group1-sha1`、
  `-o HostKeyAlgorithms=+ssh-rsa`。
- 只跑 nmap 不跑 ssh 就下结论 → 把「编译默认支持」当成「运行配置允许」，误报。
- 握手报 `no matching key exchange method found` / `no matching host key type found` = 服务端禁用，阴性。
- 走代理时可能被中间层代答 SSH banner，必须先做 host key 指纹并与主机内文件比对。
- 该条不是 getshell 路线：拿到 group1-sha1 可用 ≠ 能登录；不要把低危加固项写成 high/critical。