# MySQL 8.x 免认证账户枚举预言机（auth 插件切换差分）+ TLS 认证客户端（实测版）

## 判据（auth-switch 差分）
1. TCP 连接后读 greeting：`pkt[0]==0x0a`，版本串在偏移 5，默认插件名在尾部；**greeting 的默认插件 ≠ 真实账户插件**（native 只是 MySQL 对不存在用户的默认回复）。
2. 发 HandshakeResponse41（caps=LONG_PASSWORD|PROTOCOL_41|TRANSACTIONS|SECURE_CONN|MULTI_RESULTS|PLUGIN_AUTH，max_packet=1<<24，charset=0x21，user+length-prefixed scramble+插件名）：
   - 回 `0xFE <插件名>\0 <20字节nonce>` = **账户存在且 host 匹配**（枚举命中）；
   - 回 `0xFF err1045` 无切换 = 用户不存在或 host 锁定（host 白名单账户从外部看与不存在同型）。
3. MySQL 8.0 对 caching_sha2 账户**即使客户端已请求同插件也必发 switch 附新 nonce**——用 nonce 重算 scramble 后继续。

## scramble 公式
- mysql_native_password: `SHA1(pw) XOR SHA1(salt + SHA1(SHA1(pw)))`
- caching_sha2_password: `SHA256(pw) XOR SHA256(SHA256(SHA256(pw)) + salt20)`
- fast-auth 失败回 `0x01 0x04` → 走 TLS 后发明文 `pw+\0`（或无 RSA 时请求公钥 0x02）；sha256_password 在 TLS 下同样发 `pw+\0`。

## TLS 通道
CLIENT_SSL (0x800) 的 32 字节 SSLRequest（seq=1）→ `ctx.wrap_socket()`（check_hostname=False）→ TLS 内发完整握手包（seq=2）。MySQL 8.0 默认 TLS1.2/1.3 可用。

## 三步复现（免认证，照抄可跑）
1. TCP connect `<target>:3306` → 读 greeting（pkt[0]==0x0a，记录版本串与尾部默认插件名）。
2. 发 HandshakeResponse41：caps=CLIENT_PROTOCOL_41|SECURE_CONNECTION|PLUGIN_AUTH|MULTI_RESULTS，user=<候选名>，auth=scramble_native(pw="", salt)，plugin=mysql_native_password。
3. 判读：回 0xFE AuthSwitchRequest → 用户存在且 host 匹配（顺手记下切换目标插件名，即该账户真实插件）；回 0xFF ERR 1045 → 阴性（不存在或 host 锁定，二义）。逐名替换 user 重复第 2-3 步即完成字典枚举。

## 实测回显样本（判据钉死用，2026-11-03 @166.75.90.253:3306）
- user=root 请求 mysql_native_password → 服务器回 AuthSwitchRequest 原始 hex：
  `fe 63616368696e675f736861325f70617373776f726400 522e3876250e5c47196c182e17070e7e0f31551a00`
  （0xFE + "caching_sha2_password\0" + 20 字节 nonce）= 账户存在且 host 匹配。
- user=test（同法 www/backup/dev/user）→ ERR packet 0xff：
  `Access denied for user 'test'@'115.152.4.120' (using password: NO)`，无任何 switch = 阴性侧。
- 插件分组：root/admin/baijia/apiuser/jnh/dbuser → AuthSwitch(caching_sha2_password)；mysql/gobaijia/bak/platform → AuthSwitch(sha256_password)；共 10 个远程可达账户名。该预言机把在线弱口令爆破的用户名字典从猜测降为已知 10 项，并修正"账户插件是 greeting 展示的 mysql_native_password"这一误判。

## 坑
- 空口令：auth_resp 发零长度；caching_sha2 全认证下发单字节 0x00。
- host cache：MySQL 默认 `max_connect_errors=100`，**按源 IP 计数**；同出口 IP 试到 ~97 连接即余量告急，触发 1126 会封源。低速率 ≥1.3s/连接、命中即停；需要续打先换出口 IP。实测预算：51 枚举 + 1 TLS + 1 + 44 口令矩阵 = 97 连接，未触发 1126。
- 阴性读法要谨慎：直接 1045 = "不存在或 host 锁定"二义，报告里必须写全两种可能。

## 对照案例（同靶标双库暴露面差异钉定）
- 166.75.90.253:3306（MySQL 8.0.45，主站集群第二宿主机）：10 账户名命中 switch，5 常见名阴性。
- 166.75.91.5:3306（源站库）：同法 18 个常见名（root/admin/test/mysql/www/baijia/gobaijia/apiuser/backup/bak/dbuser/dev/jnh/platform/user/web/game/cms）全部直接 1045 零 switch → 无 '%' 宽 host 可达账户。

## 证伪条件
MySQL 后续关闭 auth-switch 差分（8.0 全部账户统一默认插件行为变更）或防火墙收窄 3306 → 本预言机失效。

## 复用
完整实现见 ARTEX 会话 conv-13/mysql_lib.py（v1 枚举版）与 mysql_lib2.py（v2：TLS + try_login + connect/MySQLConn 查询类，命中凭据后可直接 SHOW DATABASES/SELECT/INTO OUTFILE/general_log 武器化）。