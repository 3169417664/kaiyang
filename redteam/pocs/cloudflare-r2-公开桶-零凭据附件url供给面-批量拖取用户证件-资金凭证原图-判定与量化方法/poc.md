## 适用条件

目标某域名（如 media.xxx.tld）返回图片直链，疑似对象存储公共桶。需要有（或能枚举出）一批附件 URL。

## 步骤

### 1) 判定是不是公共桶而非 web docroot
```bash
curl -sk https://media.xxx.tld/ -o r.html -w '%{http_code} %{size_download}'
grep -o 'Is this your bucket?' r.html      # R2 公共桶特征页
grep -o 'developers.cloudflare.com/r2/data-access/public-buckets/' r.html
curl -sk https://media.xxx.tld/cdn-cgi/trace   # 200 说明走 Cloudflare 边缘
```
S3 类似特征：`<Code>NoSuchBucket</Code>` / `ListBucketResult`。

排除"同源 docroot"：把同一 key 拿去请求其它主机（源站直连、主域）应全部 404；用反向的 `Host:` 头对照做阳性验证。

### 2) 确认匿名可读 + 无签名/无过期
```bash
curl -sk -I https://media.xxx.tld/moonex/<32hex>.jpg
```
必须同时看：`200`、`content-length` 完整、`etag`、`last-modified`；并确认**没有** `X-Amz-Signature`/`Expires`/`X-Amz-Credential`、没有 `content-disposition`、没有 `x-content-type-options: nosniff`（缺 nosniff + 缺 attachment = 浏览器内联渲染）。

### 3) 找零凭据的 URL 供给面（决定能否"批量"）
这是把"单条可读"升级为"大规模泄露"的关键。常见形态：
- 详情/列表接口按自增 ID 回显附件直链（`POST /api/ticket_details ticket_id=N`、`GET /event/?id=N`）；
- 前端 SSR 页面/JS bundle 里硬编码的 CDN 路径；
- 公开的 sitemap / RSS / wp-json media 列表。

实测 `ticket_id=1..N` 顺序枚举，记录有效上限（本次 760）。

### 4) 全量批量取回 + 完整性校验（必做）
```python
# 并发 6，逐条记录 code/bytes/ctype/etag，并本地算 md5
etag_match = (etag.lower() == local_md5)   # True 说明是原图整份，不是缩略图/占位图
```
输出汇总：成功数/总数、总字节、状态码分布、content-type 分布、ETag 命中率。**没有这一步的漏洞报告会被严重度低估。**

### 5) 内容性质判定（决定 severity）
```bash
tesseract img.jpg - -l eng --psm 3
```
关键词分类（按命中计数）：
- 证件：`government of india` / `income tax department` / `permanent account number` / `aadhaar` / `pan card`；正则 `\b[A-Z]{5}\d{4}[A-Z]\b`（PAN）、`\b\d{4}\s\d{4}\s\d{4}\b`（Aadhaar 12 位）、`DOB:? ?\d{2}/\d{2}/\d{4}`；
- 资金凭证：`upi transaction id` / `utr` / `transaction successful` / `paid to` / 账号尾号 `XXXXXX\d{4}`；
- 加密地址：`0x[a-fA-F0-9]{40}`（EVM/BEP20）、`T[1-9A-HJ-NP-Za-km-z]{33}`（TRON）。

同时统计工单分类（Withdrawal/Deposit/KYC 等）作为业务语义佐证。**证件原图存在 = high**；纯业务截图无个人标识 = medium/low。

### 6) 必做的证伪与边界测试（避免误报）
| 测试 | 目的 |
|---|---|
| 随机 32hex key → 期望 404 | 证明不可枚举，别写"可遍历全站" |
| URL key == 内容 md5？ | 若相等 → 内容寻址 → 可被内容反查/碰撞；不等则 key 随机 |
| md5(ticket_id/email/name/ref) == key？ | 测试 key 可预测性 |
| 伪造 `Referer`/`Origin` → 仍 200？ | 无 hotlink 校验 |
| `Range: bytes=0-1023` → 206？ | 分片可绕过单次下载审计 |
| `PUT` 写 html → 401？ | 只读则无存储型 XSS 路径 |
| `?response-content-disposition=` | 被忽略则无法覆写下载头 |

## 坑

- **只验证 1 条样本会低估严重度**：本次原报告只验 1 条（medium），全量后确认含 Aadhaar/PAN 原件 + 95 个 UPI 交易号 + 177 个钱包地址，应上调 high。
- **key ≠ 内容 md5** 时不要写"key 是内容哈希"；ETag 才是内容 md5。
- 桶不可列举 ≠ 不可批量：只要应用侧有顺序 ID 的详情接口，就能拿到全量 URL，攻击链完整。
- OCR 会把地址/卡号打断成多行，正则要先 `re.sub(r"\s+"," ",t)` 或放宽分组再匹配，否则漏检（本次 BEP20 地址第一次 0 命中就是这个原因）。
- 证据落库时保留 `mass_result.json`（URL→状态/字节/ETag/md5/工单归属）与 `evidence_index.csv`（敏感字段清单），报告里给可核对的数字，不要只写"存在泄露"。
- 全程只读：不要 PUT/DELETE 目标对象，不要下载后对外传播他人证件。