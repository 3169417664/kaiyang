# mm555.co 盘站源站族 8 台 SSH 面收口（2026-11-14 实测）

## 判型打法（可复用）
paramiko Transport.start_client 后 auth_none(user)，捕 BadAuthenticationType.allowed_types：
- allowed 含 password → PasswordAuthentication 全局开启，可走口令验证
- allowed 仅 publickey → PasswordAuthentication no，口令路线直接关闭（除非拿私钥）
- 随机不存在用户名对照：allowed_types 与真实用户名相同（OpenSSH fake-auth 防枚举）→ 不能用于用户枚举
- 口令试错两形态：BadAuthenticationType(['publickey'])=该机密码认证关闭；纯 AuthenticationException=密码认证开、口令错
- 局限：8.9p1 的 USERAUTH_FAILURE allowed 列表不按 PermitRootLogin 过滤（root 与普通用户相同），无法从协议面区分 PermitRootLogin yes/prohibit-password

## 本靶标结果
- 密码开放（可口令验证）：43.154.41.169、101.32.58.61（8.9p1-3ubuntu0.13）、216.250.96.42（8.9p1-3ubuntu0.18）
- 仅公钥：194.29.187.171、216.250.97.135、194.29.187.202（8.9p1-3ubuntu0.18）、103.73.67.194（9.6p1-3ubuntu13.20）、34.80.238.21（9.2p1-2+deb12u10）
- 运营模式口令（Mm555.co 年份/符号变体 2024/2025、Mm555.com、Mp555.com、Mm555@123、Mm555555、Mm555123、Mm123456、As123123!/.、As@123123）× root/ubuntu/admin/www/mysql 共 151 次 → 全 miss
- 累计每台 20+ 认证失败零封禁零限速 → 无 fail2ban（拿到有效凭据可低速喷洒，不必担心锁定）

## regreSSHion (CVE-2024-6387) 证否
banner 发行版补丁号全部 ≥ 修复版：Ubuntu 22.04 3ubuntu0.13/0.18 ≥ 0.10（USN-6859-1）；Debian 12 deb12u10 ≥ u3（DSA-5724-1）；Ubuntu 24.04 3ubuntu13.20 ≥ 13.3 → 8 台均已打补丁。且公开 PoC（kb 182）仅 DoS 级，真 RCE 需 1/10000 竞态+海量连接，对生产源站高动静，不投入。cve_search 语料无其他满足「远程+预认证+RCE」的候选。