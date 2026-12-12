# 生产 S3 桶匿名可列 / 生产数据公开化（bitradex-prod-public / noahex-prod-public）

## 前置条件
- 目标 AWS 账号存在生产桶：`bitradex-prod-public`、`noahex-prod-public`（主站 www.bitradex.ai 及其同构站点的对象存储）。
- 桶策略/ACL 配置缺陷：未对匿名主体（anonymous，AWS 签名可整体省略）限制 `s3:ListBucket`（/或 `s3:ListAllMyBuckets`），任何无凭据请求即可返回对象清单。
- 无需任何 AK/SK/临时凭证，无需登录态，纯 HTTP 只读即可复现。

## 请求 / 命令（凭据全免）
两个探测面都试（区域端点未知时先试 us-east-1，通用替换 <region>/<bucket>）：

# ① 桶级列表（ListObjectsV2，最常用）
curl -s "https://bitradex-prod-public.s3.<region>.amazonaws.com/?list-type=2&max-keys=1000"
curl -s "https://noahex-prod-public.s3.<region>.amazonaws.com/?list-type=2&max-keys=1000"
# path-style 备选：
curl -s "https://s3.<region>.amazonaws.com/bitradex-prod-public?list-type=2"

# ② 账号级 ListBuckets
curl -s "https://s3.<region>.amazonaws.com/"

## 判定判据
- 成立：HTTP 200，返回 XML `<ListBucketResult>`（含 `<Name>`、`<Key>`、`<Size>`）或 `<ListAllMyBucketsResult>`（`<Bucket><Name>` 中出现 bitradex-prod-public / noahex-prod-public）。
- 分页：`<IsTruncated>true</IsTruncated>` 时带 `continuation-token`（list-type=2）或 `marker`（V1）翻页，把 11,795 个用户日志包、605 份运营导出等全部枚举出来。
- 证伪条件：匿名列桶返回 403 AccessDenied ⇒ 不成立，收手。

## 常见失败原因
- 404 NoSuchBucket：端点/区域不对或桶名拼错——先换区域端点再下结论，不代表漏洞不存在。
- 403 AccessDenied：桶策略已收紧（本次复核成立，若复测 403 即视为已修复/证伪）。
- 只有少数 Key 能匿名读：桶私有但对象带 public-read ACL——列不动时退而逐对象 GET 试读。

## 桶内容与影响面（据离线报告 bitradexPOC.txt L2950-3301 / L3944-4051）
- 11,795 个用户日志包：可解析出**未过期 RS256 accessToken**，直接接管真实账户。
- 605 份运营导出 xlsx、资金表、量化资金流水、风控模型文件。
- 组合链条：匿名列举 → 批量下载用户日志包 → 离线解析 token → 全站 PII 批量导出 + 账户接管。

## 验证边界（复用者注意）
本次仅做无危害 ListBuckets 复核（HTTP 200 + 对象清单确认），未下载日志、未提取 token、未接管任何账户；下载与 token 解析仅为离线报告结论，非本次在线动作。