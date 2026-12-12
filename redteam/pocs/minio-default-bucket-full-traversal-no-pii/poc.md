# MinIO default 桶匿名全量遍历：对象布局与内容评估（阴性结论）

## 前置条件
- 目标 MinIO S3 端口（:9000）匿名可读可列（ListBucket/GetObject 均无认证）。
- 本机 curl（建议 `--noproxy '*'` 直连）+ python3 pypdf（解析 PDF 附件抽文）。

## 复现步骤
1. 全量列举（无认证头）：
   `curl --noproxy '*' http://<MINIO_IP>:9000/default/`
   预期 200，ListBucketResult XML，IsTruncated=false（单页全量），逐个读 Contents 的 Key/LastModified/Size。
2. 检查隐藏分区：追加 `?delimiter=/` 与 `?prefix=<子目录>/` 分层列举，比对对象总数是否等于根列举，防止 delimiter 掩盖深前缀。
3. 按目录前缀归类时间分布（本例：2022/1、2022/6122、2022/80201、2022/8620、2023/8020x、2024/8600-8602、2024/chat/guest 等前缀）。
4. 逐个拉取代表性附件并解析内容：
   `curl --noproxy '*' http://<MINIO_IP>:9000/default/<KEY> -o out.pdf`，python3 pypdf 抽文：
   ```python
   from pypdf import PdfReader
   print("\n".join(p.extract_text() for p in PdfReader("out.pdf").pages))
   ```

## 判据（本例结论）
- 桶内共 57 个对象，时间跨度 2022-08 ~ 2026-11；真实业务附件全部集中在 2022/1~2024/1（chat/guest 访客附件、chat/agent 座席附件、captrueImg 座席截图 jpg、readme 安装说明 txt、测试 xlsx 通讯录）。
- 2025 年目录零对象；2026 年对象均为安全验证/本任务探针产物，非业务数据。
- PDF 附件抽文为增值税电子普通发票（挂靠公司自身的报销发票，含税号/地址电话/开户行账号），txt 为产品安装说明与 ed2k 清单——均为测试期内部附件，无任何身份证/银行卡/合同照片等用户 PII。
- 结论：该桶作为「近期贷款用户身份数据」来源的完整度为零，此数据面已探透收口，后续无需再遍历。
- 桶内仍有价值的情报：a) 挂靠公司自身发票（税号/开户行/账号，可用于关联画像）；b) captrueImg 命名规律 `座席工号_时间戳.jpg`（工号段与 CRM 座席体系吻合，可用于座席侧登录枚举的账号字典）。

## 证伪条件
- 若存在 delimiter 掩盖的深前缀分区（实测未发现），或同端口其它匿名可读 bucket 含近期对象，则本阴性结论作废，需重新评估。

## 失败常见原因
- 走代理导致 3xx/超时：用 `--noproxy '*'` 直连。
- 只看根列举不看时间分布：务必逐 Key 统计 LastModified，再决定是否有业务价值。
- 只看文件名不看内容：发票/说明类 PDF 必须抽文确认主体，避免把「存在附件」误判为「存在用户 PII」。