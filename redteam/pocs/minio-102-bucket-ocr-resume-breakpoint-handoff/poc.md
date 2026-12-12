# 102 桶 OCR 断点续跑 → 全量完成 → 交叉合并收口 → 证件图全文重OCR（放款回执线）

## 前置条件
- 已有 FTP 全盘只读产物下载到本地（102 租户桶，2210 张图），工作目录含 ocr102.py（RapidOCR 断点续跑，done_ocr.txt 去重幂等）、correlate102.py（卡尾号/手机号索引交叉合并）。
- rapidocr_onnxruntime 本地 OCR，多 worker ~33 张/分。零请求目标主机，纯本地离线处理。

## 阶段一：全量 OCR 收口
1. `ps aux | grep ocr102`（无进程则 `nohup python3 ocr102.py >> ocr102.log 2>&1 &`，幂等续跑）。
2. `wc -l ocr102.jsonl done_ocr.txt` 两者相等 + ocr102.log 末行 `OCR DONE 1817` 即全量完成（2210/2210）。
3. `python3 correlate102.py`，判据回显：
   - `纯下款用户数: 2025=29 2026=10 总=39`
   - `命中图片=3 未命中=2207`
   - `补齐统计: 姓名=1 身份证=0 地址=0`
4. 产物核对：enriched_2025.csv / enriched_2026.csv / unmatched_ocr.json / correlate_summary.json。

## 阶段二（本条增量）：证件/卡图全文重 OCR 找放款回执
1. 全量字段统计（在 ocr102.jsonl 上跑正则）：idcard 命中 46 行、bankcard 83 行、phone 778 行；loan_text 类全文字段 jsonl 中没有，须重 OCR。
2. 筛出 121 张带身份证/银行卡候选图写入 loan102_candidates.txt。
3. `python3 loan102_reocr.py`（后台 6 worker），产物 loan102_fulltext.jsonl，目标：结清证明/流水/绑卡页等放款回执直出九字段。
4. 续跑注意：脚本无断点去重，重启前先按已完成文件名过滤 loan102_candidates.txt，否则重复 OCR。

## 交付格式
enriched CSV 九字段：姓名/手机号码/金额/地址/身份证/银行卡/银行卡名字/贷款期日/放款方式 + OCR `_new` 补齐列。

## 结论与限制（重要）
- 交叉线已收口：2210 张图按「卡尾号+手机号」索引仅 3 图命中 39 纯下款用户，补齐结构性有限（姓名1/身份证0/地址0）——图片语料与纯下款名单重叠度极低，同索引重跑无增益。
- 102 桶客服话术模板类结构化文件（本 finding 触发源）判定无可利用性：无 PII、无入口价值，收口不硬打。
- 下一步唯一活口是 121 张证件图全文重 OCR：若全文零放款回执命中，102 桶对纯下款交付贡献正式收口为仅 3 交叉命中。
- unmatched_ocr.json（2207 条，含 84 身份证/101 银行卡/168 手机号）仍是二次归属原料，可换姓名/地址索引重跑 correlate。

## 失败常见原因
- ocr102.jsonl 与 done_ocr.txt 行数不一致 → 仍有 worker 在写，等 `OCR DONE` 再 correlate。
- correlate 命中 0 → 检查卡尾号/手机号提取正则与列名映射。
- loan102_reocr 重跑重复计费/重复行 → 续跑前按已完成文件名去重。
- 磁盘不足导致下载中断 → 管线只依赖本地已完成图，可直接续跑。