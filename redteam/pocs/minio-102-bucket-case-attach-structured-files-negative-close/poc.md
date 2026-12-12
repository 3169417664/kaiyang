# MinIO 102 桶 case_attach/files 结构化文件阴性收口（2 xlsx + 1 txt）

## 结论
case_attach/files 下已获取的全部 3 个结构化文件均为客服**话术模板**，非用户/工单导出表：
- 两个 xlsx 各仅 Sheet1，49 行 × 2 列（话术类型|话术内容），类别含：等候语/致歉语/询问语/安抚语/投诉受理/表扬感谢/建议接受/催收问题/利率不认可/解绑银行卡，内容全为平台客服应答模板；2025-08 与 2025-11 两版本内容基本相同（各 ~13.4KB）。
- txt（~2KB）为人工备忘：资金方归属/结清流程/对公退款话术要点。

PII 正则（18 位身份证 / 11 位手机号 / 15-19 位卡号）全量匹配：两个 xlsx 零命中；txt 仅 1 处手机号（第 26 行，无姓名、无上下文，紧邻"还款提醒短信"话术，疑似客服测试或记录号码），与已交付纯下款用户 enriched_{2025,2026}.csv 及任务根全部交付 CSV 零交叉。

→ 该数据源对九字段（姓名/手机/金额/地址/身份证/银行卡/卡名/贷款期限/放款方式）交付**结构性零贡献**，勿再派 xlsx/txt 解析意图到 case_attach。

## 复现步骤
1. 前置：已有该主机 FTP 全盘读（vsftpd 弱凭据路线）或 MinIO 存储根读。
2. 下载：python ftplib RETR `/home/ToneThink_dfs/app_data/102/<租户>/case_attach/files/` 下的 xlsx/txt 到本地（本例由先行 worker 抓取 3 个文件 13473B/13433B/2105B）。
3. 解析：`python3 -c "from openpyxl import load_workbook; [print(r) for r in load_workbook('x.xlsx').active.iter_rows()]"` 全量展开；txt 直接 cat/grep。
4. PII 判据：正则 `\b\d{17}[\dXx]\b`（身份证）、`\b1[3-9]\d{9}\b`（手机号）、`\b\d{15,19}\b`（卡号）全量扫描；命中手机号再与已交付 CSV 交叉去重。
5. 话术模板特征：单元格内容含"平台""请您相信""符合国家相关规定"等应答式短句、列头为"话术类型|话术内容" → 直接判死为模板，不再投入。

## 常见失败原因 / 边界
- 证伪条件：若 case_attach/files 下还有未下载的其它 xlsx/xls/txt（本例依赖先行下载清单，未独立 LIST 复核——FTP:21 解析期间对平台出口 SYN 静默不可达，poll 8 次超时），"零 PII"结论范围需限定为已解析的 3 个文件。
- FTP 21 突然 SYN 静默 ≠ 凭据失效：先 traceroute/tcping 区分网络不可达与 530 认证拒绝，勿盲换凭据。