2026-11-12 i2396 用 getCaseReport 零鉴权通道（比 getAiQaInfo UNION 线更干净，root 113 库全可读，含 COLUMNS 特判绕过技法）做终局复核，与此前 getAiQaInfo 线结论一致且补齐缺口：

① 一发九字段定点探针（finding 2274 建议但从未执行的 WHERE TABLE_SCHEMA LIKE 'v700%' AND COLUMN_NAME IN LOAN/BANK/CARD/IDNO/DUEDATE/PAYTYPE/PAYWAY）：CCNT=27，全部为——CRM_CUSTOMER_CREDIT.INV_BANK/INV_BANK_ACOUNT（发票银行，v700_callthink_crm_102 此表 COUNT=0 行）、CTS_OPIDK_INFO.CARD_TYPE/CARD_NO（运营商卡，52 行全空）、cts_project_group_axb_number.CARD_*（AXB 中间号）。零银行卡语义列。
② 全实例 113 库 order/loan/disburse/grant 语义表名：TCNT=0（一张都没有）。
③ 全实例 LOAN/IDNO/DUEDATE/PAYTYPE/PAYWAY 列：仅 callthink_crm_423.CRM_CASE2/3 loan_amount/loan_time/loan_term/loan_date——本轮 COUNT 复核 CRM_CASE2=0、CRM_CASE3=0（空表），且 crm_423 已被 #2305 证实为丰宁农商行无关租户。
④ 全实例 CARD 列：CTS_OPIDK_INFO（运营商卡）、axb_number（AXB 中间号）、sso_entetelephonewhitelist.IdentityCard（白名单）、crm_callback_task_N.CARD_ID（工单ID）、veh_*（车辆/油卡）、crm_sale_refund.CARDID——无银行卡语义。
⑤ crm_102 表清单 189 张全量拉取（尾段补齐）：全部为呼叫中心工单/知识库/字典/回访表，无 order/loan 承载表。

终局结论：v700 家族及全实例 107/113 库不存在 order/loan 语义且 COUNT>0 的 25/26 承载表。25-26 纯下款九字段中银行卡/银行卡名字/身份证/金额/贷款期日/放款方式 6 个字段在数据库层结构性零承载（姓名/手机/地址已由 CRM_CUSTOMER 与既有交付覆盖）。九字段交付唯一剩余路径：MinIO/FTP 图片语料 OCR 线（102 桶 2214 附件 + default 桶 chat/guest-*）。注入线永久收口勿再重派。