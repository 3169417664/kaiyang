# 发票附件 S3 桶对象级匿名可读：pdf_url 对象键无签名 → 永久下载发票 PDF（含商户/客户 PII）

## 一句话

发票附件桶开了**对象级公开读**（对象 ACL `public-read`，或桶策略对 `*` 放行 `s3:GetObject`），
而 `ListBucket` 被拒绝。发票服务下发的 `pdf_url` **只含对象键、不带任何预签名参数**，
于是「键一旦泄露 = 永久可读」：任何拿到发票链接（邮件、checkout 页、客服转发、前端接口回显）
的人，无需登录、无需 Cookie、无需签名即可下载发票原件，内容含开票方商户邮箱、客户姓名/邮箱、
发票号与金额。

> 与 KB #512（前端静态资源桶匿名下载运营 xlsx）同根因、不同面：本条打的是**业务附件桶**，
> 键的来源是业务接口下发的 `pdf_url`（而非命名规律/前端 bundle），外泄载体是**发票 PDF**，
> 且披露了 dev/staging 桶与生产桶「对象全公开、桶不可列」的同构配置。
> 键枚举路线见 KB #503（预签名键注入 → ListBucket）。

## 前置条件

- 桶对对象级 `GetObject` 放行匿名（对象 ACL `public-read` 或 bucket policy `Principal:*`）。
  **能读对象 ≠ 能列桶**，两者权限独立，403 ListBucket 是常态而非阻断。
- 拿到任一对象键，任一来源即可：
  - 发票 detail / list / pay 接口返回的 `pdf_url`（多数实现直接拼 `https://<bucket>.s3.<region>.amazonaws.com/<key>`，**不带 `X-Amz-Signature`**）；
  - 付款邮件、checkout 页面、商户后台的「下载发票」按钮地址；
  - 客服/工单里转发的发票链接（这类外流最常见）。
- 键结构常为分区路径 + 业务语义：
  `/<YYYY>/<MM>/<DD>/<uuid>-invoice-<INVOICE_NO>-<random>-<YYYYMMDD>.pdf`
  知道一张发票的键就能按日期/发票号前缀做**有限猜测**（不要在无授权前提下大规模扫）。

## 复现步骤

### 1) 确认对象匿名可读

```bash
# 环境代理常劫持 *.s3 域名 → 伪造 NoSuchBucket 或空 XML，取证时必须绕过
curl --noproxy '*' -sS -D h.txt -o inv.pdf \
  'https://<bucket>.s3.<region>.amazonaws.com/<object-key>'
head -1 h.txt
grep -i -E 'content-(type|length)' h.txt
head -c 4 inv.pdf | xxd        # 期望 %PDF
```

判据（需同时成立）：

| 项 | 期望 |
|---|---|
| 状态行 | `HTTP/1.1 200 OK`（或 HTTP/2 200） |
| Content-Type | `application/pdf` |
| Content-Length | 正常发票量级（本例 14,683B），不是数百字节占位 |
| 文件魔数 | `%PDF-1.x` |
| 幻觉排除 | 文件能被 `pdfinfo`/`pypdf` 正常解析出页数与文本 |

### 2) 两个对照（必做）

```bash
# a. 桶不可列举 —— 只说明 ListBucket 被拒，不反证对象不可读
curl --noproxy '*' -sS -o /dev/null -w '%{http_code}\n' \
  'https://<bucket>.s3.<region>.amazonaws.com/'
curl --noproxy '*' -sS -o /dev/null -w '%{http_code}\n' \
  'https://<bucket>.s3.<region>.amazonaws.com/?list-type=2'
# 期望：403 AccessDenied

# b. 不存在的桶必须 404 —— 若也返回 200/PDF，说明出口被中间层伪造，结论作废
curl --noproxy '*' -sS -o /dev/null -w '%{http_code}\n' \
  'https://<bucket>-no-such-bucket-probe.s3.<region>.amazonaws.com/x.pdf'
```

区分「对象公开」与「中间层伪造」是这条漏洞最容易出的误报，b 对照不能省。

### 3) 内容取证：证明是真实发票而非模板空文

```bash
pdftotext -layout inv.pdf - | head -40
# 或无 pdftotext 时：
python3 - <<'PY'
from pypdf import PdfReader
r = PdfReader('inv.pdf')
print('pages', len(r.pages))
print(r.pages[0].extract_text()[:800])
PY
```

成立判据：文本中出现
`Invoice No / INV-*`、`Amount + Currency`、开票方（商户）名称与邮箱、客户姓名与邮箱、
开具日期。**只记录字段种类与量级，导出/报告一律脱敏**（`<REDACTED>`）。

### 4) 同构环境横向

同一套代码在 dev/staging/生产的桶名通常只差后缀（`-dev` / `-test` / `-staging`）：
dev 桶已确认「对象全公开、桶不可列」时，生产同名桶按同一配置推断是合理假设，
用**已知的一张发票键**去生产桶对照即可证伪/证实（键不同不要暴力枚举）。

## 常见失败原因

1. **匿名 GET 403 `AccessDenied`**：该对象是私有的，或桶策略仅对特定 prefix 放行。此时只能走
   预签名路线（KB #503：把 `avatar`/`logo` 填 `/` 让服务端签出桶根 URL）。
2. **200 但返回 HTML / XML 小报文**：SPA 回落、CDN 兜底页或本机代理伪造的 S3 错误体。
   看 `Server`、`x-amz-request-id`、`Content-Type` 与文件魔数，不要只看状态码。
3. **`pdf_url` 里带 `X-Amz-Signature`**：那是预签名 URL，过期即失效，不构成本条（这条的价值在于**不签名的永久链接**）。
4. **键从接口拿到但已 URL 编码**：`/`、空格、中文要按原样解码后重新编码一次，`+` 与 `%2B` 不等价。
5. **只有 pdf_url 的域名是自建 CDN 而非 `*.amazonaws.com`**：先 `dig` 看是否 CNAME 到 S3 / 回源签名；
   CDN 层可能有防盗链，需补 `Referer` 或换直连桶域名。
6. **文件下载完整但解析失败**：多为 Range/分块截断，`curl` 加 `-C -` 续传或改用 `--http1.1`。

## 影响与延伸

- PII / 商业信息泄露：客户姓名与邮箱、开票方商户邮箱、发票号、金额与币种；对 B 端支付/钱包类产品，
  这直接构成**客户清单 + 交易体量**情报，可用于定向钓鱼与商务欺诈（伪造对账/改收款账户）。
- 「键到手即永久」放大了其他漏洞：任何一处 `pdf_url` 外泄（日志、客服截图、邮件转发、referer、
  前端 localStorage、分享链接）都等于永久数据泄露，且无时效兜底。
- dev 与生产同构时，dev 的配置缺陷可直接拿去验证生产；这类条目在资产测绘阶段就应把所有
  `<product>-*-<env>` 桶名列成清单逐一对照。
- 与 KB #503 / #512 串联：先用键注入列桶拿到全量附件键，再按本条匿名批量取 PDF，
  可按日期分区还原某段时间内的完整开票记录。

## 修复建议

- 发票/附件单独建私有桶，禁止对象 ACL `public-read`；桶策略只允许经后端角色或 CDN OAI 读取。
- 对外一律下发**短时效预签名 URL**（分钟级）或经鉴权的下载代理，不下发裸对象键。
- 桶策略显式拒绝匿名 `s3:ListBucket` 的同时，也要拒绝匿名 `s3:GetObject`——
  很多实现只补前半句，误以为"不可列举即安全"。
- 开票记录下载接口按 invoice_id 做归属校验，禁止仅凭 UUID 换取下载地址。
- 对历史已公开对象做一次权限回归（`aws s3api get-object-acl`），并评估是否已进入第三方缓存/CDN。
