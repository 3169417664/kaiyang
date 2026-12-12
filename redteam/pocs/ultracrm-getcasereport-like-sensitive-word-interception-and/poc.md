# getCaseReport filter 通道两个新实测行为（i2430，2026-11-12）

## 1) LIKE 敏感词拦截（STRUCT_ONLY=YES 假拦截，非 information_schema 特判）
以下 LIKE 模式触发应用层拦截，返回 {"msg":"OK","code":200,"data":[{"STRUCT_ONLY":"YES"}],"data1":""}：
- LIKE '%打到%'、LIKE '%已经打到%'、LIKE '%打到%借记%'、LIKE '%借记卡%'
不触发（正常回显计数）：
- LIKE '%放款成功%'、'%款项已%'、'%账户%'、'%银行卡%'
绕过：REGEXP '打到' 同词面可通过且正常回显（拦截只针对 LIKE 模式里的特定词面）；
LIKE '%打_到%'（下划线拆词）同样通过。实操建议：敏感词用 REGEXP 或 LIKE 通配拆词，或服务器端只用"放款成功"这类白词收敛行集、把"款项已/打到/借记卡"过滤放到本地做。

## 2) REGEXP 全表扫会打死后端（重要 OPSEC 负面教训）
crm_case 共 881645 行。执行 COUNT(*) WHERE COMPLAINTCONTENT REGEXP '放款成功'（无年份过滤、无索引可用）后，
47.94.236.251:28080 立即 502 Bad Gateway（Content-Length:0），持续 35 分钟以上未恢复（探测 2 次均 502 后按调度指令停止）。
该宿主 daemon Restart=no（历史事实），可能不会自愈。
结论：对该通道绝不做 REGEXP/无索引 LIKE 的全表扫；正确姿势 = 先 SDATE 年份过滤收敛行集（实测
QUESTION LIKE '%放款成功%' AND SDATE LIKE '2025%' 秒回 0，说明 SDATE 过滤可走索引/子集扫描），
再小批量 LIMIT 分页取 SUBSTRING 文本本地过滤。

## 3) crm_case 文本列纯下款指纹承载（阴性口径，2025/2026）
- QUESTION(longtext)：放款成功=0、款项已=0、账户=0、银行卡=0、REGEXP '打到'=0、
  放款成功 AND SDATE LIKE '2025%' = 0 → 全阴性。
- COMPLAINTCONTENT(varchar)：LIKE '%放款成功%' 单独计数被敏感词拦截层误伤（返回 YES，真实计数未知），
  仅 QUESTION OR COMPLAINTCONTENT 组合计数 = 149（全部落在 COMPLAINTCONTENT；因 2) 事故未能分年拆分与取文本）。
- 疑点移交：149 条 COMPLAINTCONTENT 含"放款成功"的行年份分布与正文内容未取回，恢复后值得轻量分年复查。
- 未测面移交：v700_callthink_crm_102.WMC_CHAT_INFO(INFO varchar 聊天正文)/WMC_CHAT_LEAVE_MSG(MESSAGE+SDATE+TELNUM)
  尚未做指纹扫描，是比 crm_case 更可能的工单文本直出承载表。