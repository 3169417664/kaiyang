沿 kb 624/632 的 getAiQaInfo channelKey UNION 直读通道（`99' UNION SELECT (SELECT ...),'PB2','PC3` 无 FROM 常数行，响应侧 AI_SERVER_ROBOT_HOME 直读）做实例级信息架构收口，关键结论：

1) v700% 家族（17 库：v700_callthink / _20241119bak / _ai / _cdr / _cdr_430 / _crm / _crm_101 / _crm_102 / _crm_102_bak / V700_callthink_crm_103 / _crm_601 / _hrm / _rpt / _sqc / _test / v700_talentel_log / v700_talentel_log_test）对九字段（姓名/手机/金额/地址/身份证/银行卡/银行卡名字/贷款期日/放款方式）**结构性无承载**：COLUMNS 特定载体探针 CCNT=0；仅有的 MONEY/AMOUNT/HOLDER/PERIOD 命中全是假阳性（cts_project_group_info.PAID_AMOUNT_YEAR=呼叫中心项目组计费、CRM_FORM_DESC*.EDIT_PLACEHOLDER=%HOLDER% 误配、CRM_PERSON_TAG.PERIOD、CRM_PRODUCT_DELIVER.PREMONEY=商品交付预付款且空表）。

2) **真正的贷款结构化数据在 callthink_crm_423（非 v700 前缀租户，之前从未扫过）**：
   - CRM_CASE4 = 贷款"回访登记"表单，TOT=7330 行，MONEY 非空 6721 行；列含 UNAME(姓名)/PHONE(手机)/MONEY+CKJE(出款金额)+DKZJ(贷款资金)(金额)/ADDR(地址)/IDCARD(身份证)/DKQX(贷款期限)+DTIME+SPSJ+RIQI(期日)/HFFS+DBFS+JXFS(方式)——7/9 字段，仅缺银行卡/银行卡名字。
   - CRM_CASE5 = 贷款"还款结清"表单，TOT=5934 行、SDATE≥2025-01-01 有 1305 行；列含 KHMC(客户名)/DKYE(贷款余额)+SXED(授信额度)+YDJE(逾期金额)+QXJE(欠息金额)/JKRQ(借款日期)+DQRQ(到期日期)+SDATE。
   - CRM_CASE2/3 = 贷款回访空表模板（loan_amount/loan_date/loan_term/id_number/borrower，TOT=0）。
   - callthink_crm_383.CRM_CUSTOMER 有 IDCARDNO/USERIDCARD 共 9390 行。
   - **日期列陷阱**：CRM_CASE4 的 DTIME 实为姓名（DMAX="马玉波"）、RIQI 实为码值（"423011"），真日期是 SPSJ（≥2025 有 4796 行）——取 2025/26 口径必须用 SPSJ；CRM_CASE5 用 SDATE。
   - 银行卡/银行卡名字列**全实例结构性缺失**（%BANKCARD%/%CARD_NO%/%BANK_ACCOUNT%/%BANKNAME%/%BANK_NAME%/%OPEN_BANK% 全零命中）——九字段中的银行卡/银行卡名字只能靠 MinIO 图片 OCR 线补。

3) 新增 schema 家族（此前 107 库清单未覆盖，因 %CARD%/%BANK%/%IDCARD% 扫查被 GROUP_CONCAT 分页在 callthink_857 截断 + V700 大小写排序错位）：callthink_874 / callthink_axb / callthink_callout / callthink_crm_383 / callthink_crm_423 / callthink_duansl / callthink_ob / callthink_paas / cloud_sms / talentel_log(_874/_fs/_zhbx/_test，均为聊天/电话日志非贷款)。