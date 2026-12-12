# eth20260929.pcap（84MB，2026-09-29 10:28-10:29 内网抓包）dpkt 全量本地解析

## 前置条件
- 已有 FTP 只读（uftp/ultratel）下载的 pcap：/home/export/eth20260929.pcap（零请求目标主机，纯本地解析）
- pip install dpkt
- 产物脚本目录：/opt/artex/data/tasks/18/i2378/

## 拓扑结论（已还原）
- 公网 47.94.236.251:28080 == 内网 172.17.70.143:28080，同一 UltraCRM 服务器（pcap 内坐席经公网回源同端口）
- 172.17.49.207 = 前端代理（转发公网坐席/用户流量 + 注入 X-Real-IP）
- 172.17.70.143（应用 web）→ 172.17.70.144:18306（MySQL，root/UltraTel@5266 配置库）
- 172.17.70.143 → 172.17.49.208:18307（MongoDB，V700_CALLTHINK_CRM 库 WBC_CHAT_LOG 聊天写库+查询）
- 172.17.49.208:15042 = UTOS/monserver 监控（token 71f0866a338b35222e276a36e88ed986）

## 复现步骤
1. `python3 p2_export.py` — dpkt 按 DB 端口分桶重组 TCP 双向流
   判据：列出 13 条 172.17.70.143→172.17.70.144:18306 MySQL 流 + 172.17.70.143→172.17.49.208:18307 Mongo 流
2. `python3 p5.go.py` — MySQL 协议解析 COM_QUERY+结果集
   判据：回显抓包期内字面 SQL：select/insert 涉 CTS_CONFIG、CRM_CASE(满意度)、CRM_GROUPINFO、CTS_IXN、MCI_HD202609(会话记录)、bryc_callthink、TTS/ASR 媒体、crm_loginlog、talentel sqc_log；60 个唯一手机号（坐席外呼）+ 中文员工姓名明文可见
3. `python3 p7_http.py` — 全 pcap HTTP 请求收集
   判据：47.94.236.251:28080 出现 POST /system/odbc_api/getTableInfo/tonethink/5199 + Cookie UltraCRMSID_28080=BDAD5DB...（管理会话面公网可尝试）

## 阴性判据（最值钱）
18306 MySQL 全量 300+ 字面 SQL 均为呼叫中心/配置表：**零身份证、零银行卡、零金额**。贷款九字段不在外包客服 MySQL 配置库——打同类目标时别在这条线上耗，直接转 MinIO/FTP 截图 OCR 管线（见 kb 622）或前端代理后的真实贷款后端。

## 失败常见原因
- pcap 为 Linux-SLL/ cooked 抓包时需按正确 linktype 解链路层头，否则 dpkt 直接报错
- MySQL 流为长连接多语句时需按 sequence 顺序重组，乱序会导致 COM_QUERY 截断
- gzip/chunked 的 HTTP 响应需解压后再 grep，否则漏掉请求正文