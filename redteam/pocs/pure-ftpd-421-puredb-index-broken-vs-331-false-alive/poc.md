# Pure-FTPd puredb 索引损坏（PASS 恒 421）判据 · 两实例

> 已合并两个独立实例：① 43.242.201.35:21（upgptplus.com 源站，task#222 / finding 3467）；② 154.36.161.60:21（50.zz2027.xyz 真实源站，task#255 / finding 4066，含 STARTTLS 证书自证 BT-PANEL）。
> 核心结论：USER 恒 331 是假阳性（pure-ftpd 在 USER 阶段不查后端库）；只有 PASS 后出现 230 才算通。PASS 恒 421 ⇒ puredb 索引库损坏、口令面只能判「不可判定」（不能写成「全阴」）；同时该 421 在未认证阶段就把认证后端类型、库状态与管理员修复命令吐给客户端，构成 info-expose（low）。

## 1. 现象（与「匿名 421」完全不同的另一种 421）

banner:
```
220---------- Welcome to Pure-FTPd [privsep] [TLS] ----------
220-This is a private system - No anonymous login
```

两阶段行为**必须分开判**：

| 阶段 | 命令 | 返回 | 含义 |
|---|---|---|---|
| 1 | `USER <任意名>`（含随机不存在名） | **331 User <name> OK. Password required** | pure-ftpd 在 USER 阶段**不查后端库**，无法据此判断认证面是否可用，也**不能枚举用户** |
| 2 | `PASS <任意密码>` | **421 Unable to read the indexed puredb file (or old format detected) - Try pure-pw mkdb** | 查库失败，**与密码内容完全无关** |

## 2. 核心判据（最容易踩的坑）

**看到 331 不等于认证面可用。** 真正的判据只有一条：PASS 之后是否出现 `230`。
若 PASS 之后恒返 `421 Unable to read the indexed puredb file`，则：
- 口令库损坏，服务端无法比对任何口令 → **即使真实口令正确也永远出不了 230**
- 该入口的弱凭据验证结论只能是"**不可判定**"，**不能写成"口令全阴"**（两者证据意义完全不同）
- 补测系统用户分支（root/www 各 1 发随机密码）可排除 `-l unix` 读 /etc/shadow 的 fallback；若同返 421，说明全部账号统一走 puredb

## 3. 阴性对照的必要性

必须夹一组随机密码作对照。若随机串与真实候选**返回同码同文案**，即证明 421 与口令内容无关，可直接收口，无需再投任何候选——这能省掉整批无效的"口令验证"。

更进一步：**随机不存在的用户名**也要单独做一组。若 `USER <随机名>` 同样 331、`PASS <随机串>` 同样 421，则同时证明「用户名不可枚举 + 421 与用户存在性无关」，两条结论一次拿全（实例二即用此法）。

## 4. 信息泄露面（vuln_class=info-expose，severity=low）

421 文案把三条内部信息直接吐给**未认证**客户端，无需任何凭据：
1. 认证后端类型：`indexed puredb`（Pure-FTPd 虚拟用户库，非 /etc/shadow、非 MySQL 表）
2. 库状态：损坏 / 旧格式（`or old format detected`）
3. 管理员修复命令：`pure-pw mkdb`

同时该状态导致该入口的 FTP 口令面**永久不可用**（任何密码都不可能出 230），所以此处的信息泄露与"弱凭据验证轴走死"是同一现象的两面。

结构化复现（43.242.201.35:21，29 发串行，全程无写入）：
```
S: 220---------- Welcome to Pure-FTPd [privsep] [TLS] ----------
S: 220-This is a private system - No anonymous login
C: USER root
S: 331 User root OK. Password required
C: PASS <任意随机串>
S: 421 Unable to read the indexed puredb file (or old format detected) - Try pure-pw mkdb
```
判据：421 文案出现即泄露成立；同一响应（含随机密码阴性对照）同时证明口令校验无法进行。

## 5. 实例二：154.36.161.60:21（50.zz2027.xyz 真实源站）

### 5.1 可达性（21 端口不经 CDN）
```
getent ahosts 50.zz2027.xyz:21
  → CDN 边缘 23.235.185.60 / 162.4.41.76，Connection refused
  → 仅 154.36.161.60:21 开放
```
⇒ FTP 只在源站暴露，CDN 不代理 21；用域名:21 会得假阴性，必须直连源站 IP。

### 5.2 未认证 banner / 能力面（比实例一多泄露两项）
```
220---------- Welcome to Pure-FTPd [privsep] [TLS] ----------
220-You are user number 1 of 50 allowed.        ← 泄露并发/用户上限 50
220-Local time is now 16:00. Server port: 21.   ← 泄露服务器本地时间
220-This is a private system - No anonymous login
220-IPv6 connections are also welcome on this server.
220 You will be disconnected after 15 minutes of inactivity.
```
```
FEAT  → 211-Extensions supported: UTF8 EPRT IDLE MDTM SIZE MFMT REST STREAM MLST MLSD PRET
        AUTH TLS PBSZ PROT TVFS ESTA PASV EPSV SPSV ESTP / 211 End
SYST  → 215 UNIX Type: L8
AUTH TLS → 234（PBSZ 0 → 200，PROT P → 200 "private"，TLS_AES_256_GCM_SHA384）
未认证 STAT / SITE HELP → 530 You aren't logged in
```
注意：`AUTH TLS` 支持但**非强制**，明文 PASS 仍可发送（这也便于直接观测 421）。

### 5.3 主判据：8 类用户名 × 3 种口令形态，全部同一条 421
```
C: USER 50.zz2027.xyz            → S: 331 User 50.zz2027.xyz OK. Password required
C: PASS <随机串>                  → S: 421 Unable to read the indexed puredb file (or old format detected) - Try pure-pw mkdb

C: USER zz_random_9f3a（随机不存在用户·阴性对照） → S: 331 ... Password required
C: PASS <随机串>                                  → S: 421（与上一组逐字相同）

C: USER root / PASS <随机串>      → 331 → 421   （排除 -l unix 读 /etc/shadow 的 fallback）
C: USER www  / PASS <随机串>      → 331 → 421
C: USER anonymous / ftp / admin / jinzhuan / zz2027 / test / wwwroot，各 PASS <随机串/空口令/口令=用户名>
                                  → 全部 331 → 421（文案逐字相同）
```
- `pass_rtt` 0.198~0.258s（本地化快速失败，非慢哈希比对特征）
- 421 后服务端**立即关闭会话**，同会话再发 USER 无响应 ⇒ 每发都要重连
- 两次独立重复复现一致

### 5.4 主机指纹（新增判据：STARTTLS 证书即可认宝塔）
```
openssl s_client -starttls ftp -connect 154.36.161.60:21 -servername <站点域名>
subject=C=CN, ST=Guangdong, L=Dongguan, O=BT-PANEL, OU=BT, CN=154.36.161.60, emailAddress=admin@bt.cn
（自签，NotBefore Jul 12 2026 / NotAfter Dec 6 2027）
```
⇒ `O=BT-PANEL / OU=BT / emailAddress=admin@bt.cn` 是该 21 端口属于宝塔主机的自证指纹，可与同机 nginx default_server、nginx_status 结论互相印证。看到这张证书即可把 FTP 与面板归到同一台主机。

### 5.5 独立复核（成熟工具，排除自研脚本误判）
```
curl -sv --noproxy '*' --user "50.zz2027.xyz:<随机串>" "ftp://154.36.161.60/"
  < 331 User 50.zz2027.xyz OK. Password required
  < 421 Unable to read the indexed puredb file (or old format detected) - Try pure-pw mkdb
  * We got a 421 - timeout

curl -sv --noproxy '*' --user "anonymous:anonymous@example.com" "ftp://154.36.161.60/"
  → 331 → 421（同文案）
```

### 5.6 影响判定（实例二）
- 泄露：认证后端类型（indexed puredb）、库损坏状态、修复命令、用户上限 50、服务器本地时间、扩展能力表
- 判据价值：随机不存在用户与真实候选同码同文案 ⇒ 421 与口令内容及用户存在性完全无关 ⇒ 认证在比对口令前即失败，即使真实口令正确也永远出不了 230
- 因此该入口的弱凭据轴结论只能是「不可判定」而非「全阴」；21 端口**不能**作为 `PUT` 文件进 `/www/wwwroot/<站点>` 的写入原语，主机控制面在此方向不存在
- 定级 low：仅泄露运维状态信息，无凭据、无数据、无控制权

## 6. 附带产出的拓扑价值

该文案通常出现在面板迁移/换机后未重建库的场景，可作"主机运维缺位"的旁证——说明该机近期被搬过家或 puredb 文件被替换，但不代表存在可登录账号。两实例都是宝塔主机（BT-PANEL），可推测为宝塔面板迁移站点后未执行 `pure-pw mkdb` 的共性运维缺陷。

## 7. 复核工具

`curl -sv --noproxy '*' --user "root:<随机串>" "ftp://<ip>/"` 即可独立复核，回显 `331 ... Password required` → `421 Unable to read the indexed puredb file`，与自研脚本结果应完全一致。

## 8. 证伪条件

任一条成立即「认证后端损坏 / 口令面不可判定」不成立：
1. 任一用户名 PASS 后返回 `230`（登录成功）；
2. 任一用户名 PASS 后返回 `530`（口令错误 ⇒ puredb 可读，只是口令不对，此时才可继续做弱凭据验证）；
3. 421 文案不同（例如 `421 Too many connections`、`421 Service not available`），属其它成因，不要套本条。

## 9. 失败/假阴性速查

| 现象 | 原因 / 处理 |
|---|---|
| 连接被拒 / 超时 | 用了域名:21，被 CDN 拒绝；改直连源站 IP（`--noproxy '*'`） |
| 全部响应乱码 / 卡住 | 走了平台 mitm 代理，裸 FTP 协议被破坏；必须 `--noproxy '*'` |
| 只看到 331 就下"认证可用"结论 | USER 阶段不查库，331 无意义，必须发 PASS |
| 421 后同会话继续发 USER 无响应 | 服务端已关闭会话，每发重连（正常现象，不是被封） |
| 得到 530 | puredb 可读，本条不适用，可按常规弱口令判据继续（守配额） |