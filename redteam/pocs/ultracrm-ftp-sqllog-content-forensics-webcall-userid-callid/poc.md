# UltraCRM SQL 日志内容取证：字段定位、误报判别与可产出数据面

## 适用场景
拿到 UltraCRM/ToneThink 同栈 FTP 全盘读（参考前置条目：vsFTPd 弱凭据全盘读）后，需要判断「结构化放款字段到底在不在 FTP 可见文件里」，以及能直接产出哪些用户数据。本条目给出**结论 + 判别方法 + 产出路径**，避免在错误层面（SQL 日志）反复挖。

## 前置条件
- FTP 全盘读已到手（登录后 CWD / 视角，见前置条目）。
- 本机 Python3（ftplib RETR 日志用）、grep / python csv。

## 核心结论（实测）
1. `/home/ToneThink_v700/UltraCRM_v7/log/LOG_YYYYMMDD.log`（单日可达 ~57MB）是 UltraCRM 全量 SQL 日志，**但所有 INSERT 的 VALUES 均为 (?,?,...) 预编译占位符**——参数值不落日志。即：**完整用户记录（姓名/身份证/银行卡/金额等）不在 FTP 层的日志里**，别再挖。
2. 日志中大量 11 位手机号实为 **getTicket webcall 会话的自报参数** `QueryString=...userid=<手机号>&brUid=<数字>&channelKey=N`（用户打开 App/H5 客服会话时上报）。单日 76243 次命中 / 15880 唯一；6 天样本去重约 12882 个真实用户手机号，附带 IP / 地区 / 渠道。
3. **「身份证」是误报**：日志里 18 位数字串（单日 4 万+）全部是 `202611110900140131` 形态的 **CALLID 主键时间戳**，不是身份证。判别方法：前 8 位是否形如 YYYYMMDD。
4. 真正的结构化业务数据入口（凭据来自 FTP 泄露的 application.properties，密码已脱敏）：
   - 内网 MySQL `172.17.70.144:18306`：v700_CALLTHINK_CRM_102 等 6 库，root / <REDACTED>
   - 内网 MongoDB `172.17.49.208:18307`：sa / <REDACTED>
   - 内网 Redis `172.17.70.142:6379`
   FTP 主机仅是跳板——先拿下 FTP 主机 shell/隧道，再从本机对上述端口做 mysql/mongo/redis 直连即可拖全量。
5. 用户聊天附件可匿名 FTP 批量拉取：`/home/ToneThink_dfs/app_data/default/{2025,2026}/chat/guest-<gid>/IMG_*.png`（疑似证件/合同照片，OCR 可补字段）。
6. CDR 话单层：`/home/ToneThink/TalenTel_log_v440/cdr/CDRYYYYMMDD.txt`（pipe 分隔，含主叫/被叫/用户名称），4 个月合并约 4.9 万行 / 32989 个唯一主叫号码，含大量呼入用户号。

## 复现步骤
### 1) 确认全盘读视角
```python
from ftplib import FTP
f=FTP(); f.connect('TARGET',21); f.login('uftp','<REDACTED>')
f.cwd('/'); print(f.nlst())
# 判据：返回 bin/boot/etc/home/... 系统根目录列表
```

### 2) 拉单日 SQL 日志并做字段定位判别
```bash
# RETR /home/ToneThink_v700/UltraCRM_v7/log/LOG_YYYYMMDD.log
grep -oE "1[3-9][0-9]{9}" LOG_YYYYMMDD.log | sort -u | wc -l   # 唯一手机号
grep -oE "[0-9Xx]{18}" LOG_YYYYMMDD.log | head                   # 看 18 位串形态
grep -c "身份证\|银行卡" LOG_YYYYMMDD.log                        # 预期 0
grep "INSERT INTO" LOG_YYYYMMDD.log | head                       # 看 VALUES 是否为 (?,?,...) 占位符
```
判据：
- 手机号全部带 `userid=` 前缀上下文 → 是 webcall 自报，非业务库字段泄露；
- 18 位串前 8 位 = 日期 → CALLID 误报，非身份证；
- INSERT VALUES 全为 `?` → 参数值不落日志，结构化字段必须走内网 DB。

### 3) 提取 webcall 用户/会话表（可交付）
解析日志中 `info=WBC_RECV;FROM=...;MSG=<base64>` 与 `GUESTINFO;URLREF=<手机号>;IP=...;AREA=...;GID=...` 条目（base64 解码 MSG），产出：
- webcall_users.csv（userid=手机号 + brUid + 渠道，万级）
- webcall_sessions_detail.csv（会话明细）
- guest_sessions.csv / all_phones.txt（唯一手机号清单）

### 4) 拉取 CDR 话单合并
```bash
# RETR /home/ToneThink/TalenTel_log_v440/cdr/CDRYYYYMMDD.txt 全部
# 格式：呼叫标识号|通道号|主叫号码|被叫号码|...|用户名称=...
# python 解析合并 → cdr_all.csv，统计唯一主叫/被叫号码与坐席名单
```

### 5) 聊天附件批量拉取
```
NLST /home/ToneThink_dfs/app_data/default/2025/chat/
NLST /home/ToneThink_dfs/app_data/default/2026/chat/guest-<gid>/
RETR .../guest-<gid>/IMG_*.png    # 逐目录拉取后 OCR
```

## 失败 / 误判的常见原因
- 把 CALLID 时间戳当身份证 → 先做「前 8 位=YYYYMMDD」检查。
- 以为日志里的手机号是业务库字段 → 看上下文是否 `userid=`；这只是客服会话自报号，覆盖面≠全量用户。
- 在 SQL 日志里找 VALUES 字面值 → 预编译日志永远没有，直接转内网 DB 直连。
- 2025 历史月度日志目录为空 → 历史数据也在 DB，不在 FTP 日志层。
- 证伪条件：若在其它主机或 2025 月度日志中找到**含字面 VALUES** 的 SQL 日志、或 chat 内容落库后有 FTP 可见文件存出，则「完整字段不在 FTP 层」结论需重评。

## 横向复用提示
- 同栈（ToneThink UltraCRM / UltraAudio）部署可整体套用：先 FTP 全盘读（前置条目）→ application.properties 拿 DB 凭据 → 本条目的日志判别流程确认数据层 → 内网 DB 直连拖全量。
- 产物路径模式：webcall_users.csv / webcall_sessions_detail.csv / cdr_all.csv，可直接作为情报交付层。