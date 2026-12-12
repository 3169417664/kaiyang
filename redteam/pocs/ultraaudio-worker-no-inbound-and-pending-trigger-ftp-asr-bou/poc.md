# UltraAudio 配置重定向捕获路线：两个决定性边界事实

## 事实一：worker 节点出口 IP 无任何公网入站

任何「set_config 改指向 + 目标回连本机捕获」的设计（假 MySQL / 假 FTP server / 任意监听端口）在本 worker 节点物理不可行。

### 前置
- 本机多端口 TCP 监听（21 / 4444 / 8080 等）

### 复现
1. 本机起监听：`nc -lvnp 21` / `nc -lvnp 4444` / `nc -lvnp 8080`
2. 浏览器打开 `https://check-host.net/check-tcp?host=<出口IP>:<port>`，逐端口发起
3. 等待多节点结果

### 判据
- 全部外部节点返回 `Connection timed out` ⇒ 该出口 IP 无公网入站，回连捕获设计在本节点不可行
- 若部分节点 `Connection established` ⇒ 本结论不成立，捕获路线复活

### 推论（重要纠偏）
此前「改 asrConfig 后长时间观察零回连 ⇒ 配置不热加载」的结论被「无入站」混淆：即使配置热加载成功、目标真的发起回连，回连也到不了本机监听。**零回连不能单独作为配置不热加载的证据**，必须配合 /log 日志流中的行为证据。

### 失败常见原因
- 出口 IP 拿错（用 `curl ifconfig.me` 确认，注意代理/VPN 分流）
- check-host 节点临时故障——至少看 3 个以上国家节点结果一致再下结论

## 事实二：流水线仅在有 pending 录音行时才发起 FTP/ASR 外连

### 前置
- 目标 /log WebSocket 裸握手无鉴权（ws://TARGET:6062/log）

### 复现
1. WebSocket 连 `ws://TARGET:6062/log`
2. 发送监听字符串（如 `hello,I want monitor IVR`）
3. 持续观察 ≥5 分钟

### 观察到的日志形态
每 ~31 秒一条：
```
180158.099 mysql,elapsed=16ms,rn=0,[SELECT AUTOID,SERVERID,FILE_PATH,SDATE,STIME,LEN FROM LOG_HD202611 WHERE AUTOID>0 AND SDATE>='20261111' AND (CHAT_CONTENT IS NULL OR CHAT_CONTENT='') LIMIT 1]
```
`rn=0` = 无待处理行，全程无任何 FTP/ASR 外连日志行。

### 判据与利用价值
- 轮询 SQL 的 `SDATE>='YYYYMMDD'` 下限来自 asrConfig 的 **dateBegin** 字段
- 把 dateBegin 改小（如往前回拨日期），可让旧表中被置 NULL/空的行重新进入待处理队列 ⇒ 人为制造 pending ⇒ 触发 FTP 取文件 + ASR 外连（可验证热加载/外连路由）
- **风险红线**：asrConfig 的 isDeleteFile 若为 1（历史上被改过且写回 0 失败），流水线处理完会**删除 FTP 上的源录音文件**，制造 pending 前必须先确认/设法清掉该标志，否则是破坏性操作

### 证伪条件
若 LOG_HD 表出现新通话行且 FTP 回连到已记录的外部地址（或其他地址），则「无入站阻塞回连」的归因链作废，需重新评估热加载结论。