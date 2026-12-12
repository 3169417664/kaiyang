# MySQL 3306 公网暴露 + 认证层无来源 ACL → 在线口令验证面

> 定位：这不是「已命中弱凭据验证」，而是**已证实的在线口令验证面**（认证层可被任意公网来源尝试，错误消息回显我方出口 IP ⇒ 无白名单）。
> 与既有条目的关系：kb#495 是**反例**（3306 被 IP 白名单在握手前拒绝，`1130 Host not allowed`）；kb#445 是**空口令命中**（另一目标）。
> 本条覆盖两种已实证形态：
> - **形态 A（8.0.35）**：能连、能登，且**已实证零速率限制/零账号锁定**（16 线程 25 发/s、23887 发零 1129/1130/1203）→ 无限速在线验证面。
> - **形态 B（5.7.44）**：能连、能登、**无来源 ACL、24 发无锁定迹象**；样本量小（受任务限额主动收手），**不能宣称零限速**，只能宣称"在线口令验证面成立 + 未观察到失败限速/锁定"。

## 1. 前置条件
- 目标 3306 对公网可达（无需任何凭据即可到达认证层）。
- python3 + pymysql。
- 候选口令池需过滤非 latin-1 条目（pymysql 对非 latin-1 用户名/口令会在客户端抛 UnicodeEncodeError，属客户端噪声，会被误计为服务端异常）。
- 纪律：只对授权目标、只做认证层验证；按任务给定的尝试上限（如 ≤50 次/入口、≤5 分钟）主动收手；**命中即停**，不扩大尝试面。

## 2. 第一步：协议与指纹（决定能不能打）
```python
import pymysql
conn = pymysql.connect(host="<IP>", port=3306, user="root", password="x",
                       connect_timeout=8, read_timeout=8)
# 读 handshake 字段：
#   server_version / protocol / auth_plugin / capability_lower / thread_id
```
实测回显（两宿主）：
```
# 形态 A  8.0.35
server_version=8.0.35 / protocol=10 / auth_plugin=mysql_native_password
capability_lower=0xffff / thread_id=7559954 / handshake=78B
# 形态 B  5.7.44-log
len=78 seq=0 protocol=10 server_version=5.7.44-log conn_id=311140 charset=45
capabilities=0xc1ffffff auth_plugin_data_len=21 auth_plugin=mysql_native_password
TLS support=True
```
**TLS 判据**：
- 8.0.35：并发一个 SSLRequest → `ERROR WRONG_VERSION_NUMBER` ⇒ **不支持 TLS**，口令与后续查询全程明文。
- 5.7.44：握手 capability 含 CLIENT_SSL（TLS support=True）⇒ 支持 TLS；但客户端未强制时口令仍可按 native password 明文（challenge-response，非明文传输明文口令，但可被离线爆破）传输。
- 无论哪种，**认证前的握手 banner 都是零凭据可读的**，这是判型第一步。

## 3. 第二步：基线三发（判有没有来源 ACL / 账号存在性 oracle）
分别用 ① `root`+错口令 ② 随机假用户名+任意口令 ③ `root`+空口令，各 1 发：
```
(1045, "Access denied for user 'root'@'<我方出口IP>' (using password: YES)")
(1045, "Access denied for user 'zz_no_such_<rand>'@'<我方出口IP>' (using password: YES)")
(1045, "Access denied for user 'root'@'<我方出口IP>' (using password: NO)")
```
判据：
- **三者同形同码（1045）⇒ 无账号存在性 oracle**，只能盲打语料，不能先枚举用户名。
- **错误消息回显我方出口 IP ⇒ 请求真实到达认证层、无来源 ACL**；若回的是 `1130 Host '<ip>' is not allowed to connect`，说明来源 ACL 存在，本面不成立（对比 kb#495）。
- 5.7.44 实测：`root/空` 回 `(using password: NO)`、其余回 `(using password: YES)`，两种措辞都回显来源 IP，均 1045。

## 4. 第三步：限速/锁定实证（核心，且必须区分强弱证据）

### 4.1 强证据（形态 A / 8.0.35）：并发吞吐矩阵
16 线程、每线程独立 `connect()+authenticate`、逐发落盘（一行一 (user,pass,code,elapsed)）：
```
=== FINISH abort=CAP_SEC sent=14223 hits=0 elapsed=561s rate=25.36/s ===
codes = {"1045": 14223}
```
吞吐矩阵（每档 160 发假用户名，测的是服务端压制而非口令正确性）：

| 并发 | 实测吞吐 |
|---|---|
| 4 线程 | 6.41 /s |
| 8 线程 | 12.76 /s |
| 16 线程 | 24.32–26.44 /s |

**判据（全部满足 ⇒ 零限速）**：
1. 吞吐随并发**线性增长**，无平台期（服务端未限流）。
2. 全程 **零** `1129 Too many connections` / **零** `1130 Host not allowed` / **零** `1203 max_user_connections` / **零** `1226` / 零连接拒绝。
3. 同一用户名连续失败数千次后仍返回 `1045`（无账号锁定、无递增延迟）。
4. 累计 23887 发仅 2 发为客户端 `UnicodeEncodeError`（非 latin-1 口令），**服务端侧零限制**。

单账号成本估算：25 发/s ⇒ 2836 组高先验语料 ≈ 2 分钟；6 万条池 ≈ 40 分钟。

### 4.2 弱证据（形态 B / 5.7.44）：限额内序列探测
24 组常见弱凭据，分 3 轮串行，逐发记录 code/elapsed：
```
第 1 轮（8 组，20.0s）：root/root 3.83s、root/123456 3.34s、root/空 4.45s、root/password 1.34s、
                      haze/haze 1.28s、root/haze 2.23s、haze/haze123 2.35s、demo/demo 1.14s
第 2 轮（8 组，21.9s）：root/root123、root/12345678、root/admin、root/mysql、
                      hazewang/hazewang、admin/admin、test/test、root/1qaz2wsx   → 全 1045
第 3 轮（8 组，16.9s）：root/hazewang、root/haze、hazecard/hazecard、mysql/mysql、
                      root/1234、root/000000、haze/123456、root/hazecard        → 全 1045
合计 24 组 / ≈58.8s（任务上限 50 次、5 分钟的 48% 与 20%）
```
**判据（只能下到这个强度）**：
- 24 发全程 1045，**零 1129/1130/1040/1203**，单次 1.1–4.5s，无递增延迟 ⇒ **未观察到失败限速与账号锁定**。
- 但 24 发**不足以证明**零限速（无并发矩阵、无平台期判定、无同账号数千发重放）⇒ 结论只能写"在线口令验证面成立 + 无 ACL + 未见锁定迹象"，**不能写"无限速"**。
- 遇 `1045` 是口令错误，**不是**源 IP 封禁，不触发"遇拒绝即停"；只有 1129/1130/1040/1203 才应停。

## 5. 命中后的价值（为何这条值得打）
命中 root 即直读：
- `users` 表：`role>=10` 的 `username` / `access_token` / `password` 哈希 → 同源站 Web 会话伪造；
- `options` 表：`SESSION_SECRET`（cookie 签名密钥）、`EpayKey`、支付商户号 → 同源站 cookie 伪造与充值回调伪造的最短通路。

因此 medium → 命中即 critical。**未命中任何口令时，仅定 medium「验证面暴露」，不构成已接管。**

## 6. 证伪条件（任一出现即判读作废）
- (a) 任一 (user,pass) 返回非 1045（命中，升级）；
- (b) 同一口令重放结果变化（服务端不稳定）；
- (c) 错误消息不再回显我方出口 IP（ACL 变更，面被收口）；
- (d) 并发下出现 1129/1130/连接拒绝或吞吐进入平台期（限流已上）——此项只能用于推翻"零限速"，不推翻"在线验证面存在"。

## 7. 失败时的常见原因
| 现象 | 原因 / 处置 |
|---|---|
| `1130 Host '<ip>' is not allowed` | 来源 ACL 生效（形态见 kb#495），本面不成立，换目标别硬打 |
| `2003 Can't connect` / 超时 | 端口 filtered 或仅内网监听；先用 nc/握手对照确认 |
| `1040 Too many connections` | 目标连接池已满，可能已有他人占用；降并发或换时段，别误判为限流 |
| 大量 `UnicodeEncodeError` | 口令池含非 latin-1 字符，客户端抛错；先过滤池子，别计入服务端异常 |
| `caching_sha2_password` 且无 TLS 报 `Authentication plugin ... requires secure connection` | 该实例强制 RSA 公钥交换；改用 `allow_public_key_retrieval`/`server_public_key`；5.7/8.0 的 native 实例不受影响 |
| 单次 1–5s 的慢回包 | 跨洲链路 RTT 或服务端慢哈希，不是限速；判限速要看并发吞吐曲线，不看单发延迟 |
| 同一 IP 多域名共用一个 A 记录 | 说明目标是多 vhost 同机部署，3306 大概率同实例承载全部站点业务库；但不等于凭据可从 Web 配置推断（见 §8） |

## 8. 与 Web 侧凭据的关系（常见误判）
同主机的 Web 后台配置**通常不含数据库连接串**。实测对照：同机 9001 后台（admin/admin123 命中）拿到的 `configs` 仅含 `apiPath` 类前端调用路径（`/wechatUser/findWechatFriendPage`、`/wechatUser/findWechatRecordPage`），**无 jdbc/连接串** ⇒ **不能据后台配置推断 3306 口令**，也不能因后台命中就跳过后台的 DB 凭证搜索。

## 9. 纪律
- 只对授权目标、只做认证层验证；命中后不再扩大尝试面。
- 遵守任务给定的尝试上限（次数/时长），到线主动收手并在结论里写明覆盖率（如 24/50 次、48%）。
- 记录必须逐发落盘（sent/codes/hits/elapsed/rate），否则"无限速"无法作为证据交付；只做 24 发时不得套用"无限速"结论。