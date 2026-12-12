# DigitalOcean Spaces 桶匿名 ListBucket + 对象匿名读（ACL AllUsers READ）

## 一句话
APK 里内嵌的 Spaces 桶域名，零凭据 `GET /?list-type=2` 返回 `200 <ListBucketResult>`，
`GET /<key>` 返回 `206` 真实对象；`GET /?acl` 明文显示 `AllUsers` 组被授予 `Permission: READ`。
全量可枚举 1010 个对象键（10 个图标目录 + partners/），对象为运营素材（png/svg/pdf）。

## 前置条件
- 无需任何凭据：零 Cookie、零 Authorization、无 AK/SK。
- 网络可达 `<bucket>.<region>.digitaloceanspaces.com`（本例 DNS → 5.101.110.225，ams3）。
- **必须 `--noproxy '*'` 直连**：本机/平台代理会把 200 打成 403/502/000（最常见假阴性）。
- 只读纪律：只发 GET/HEAD + `Range:`，绝不 PUT/DELETE/改 ACL。

## 入口来源（不要靠猜桶名）
从 APK 里 `strings libapp_arm64.so | grep -i digitaloceanspaces` 可直接拿到内嵌桶域名
（本例 APK strings 原文 `https://s3-stage-native.ams3.digitaloceanspaces.com/`）。
同理可从 JS bundle / 前端配置里捞。

## 复现步骤

### 1) 主判据：匿名 ListBucket
```bash
B='https://<bucket>.<region>.digitaloceanspaces.com'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sS --noproxy '*' -A "$UA" "$B/?list-type=2&max-keys=3" -w '\n[%{http_code}|%{size_download}]\n'
```
命中：`200` + `content-type: application/xml` + 正文含
`<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/"><Name>...`
**不是** `403 <Code>AccessDenied</Code>`。

### 2) 顶层命名空间 + 逐目录全量键
```bash
curl -sS --noproxy '*' -A "$UA" "$B/?list-type=2&delimiter=/&max-keys=1000"   # 看 <CommonPrefixes>
curl -sS --noproxy '*' -A "$UA" "$B/?list-type=2&prefix=IconsCategory/&max-keys=1000"  # 逐前缀拉键
```
读 `<IsTruncated>`：为 `true` 时用 `<NextContinuationToken>` 继续分页，别只取第一页就下"全量"结论。
键名里含空格的要 URL 编码（`%20`）。

### 3) 根因取证：桶 ACL
```bash
curl -sS --noproxy '*' -A "$UA" "$B/?acl"
```
命中：`200` + `<Grant><Grantee xsi:type="Group"><URI>http://acs.amazonaws.com/groups/global/AllUsers</URI></Grantee><Permission>READ</Permission></Grant>`
（只读审计，不要改。）

### 4) 对象级读取 + 魔数校验
```bash
curl -sS --noproxy '*' -A "$UA" -r 0-127 "$B/<Key>" -D hdr.txt -o part.bin
head -c 8 part.bin | xxd        # 与 content-type 对得上：png=8950 4e47 / svg=3c73 7667
```
命中：`206` + `content-range: bytes 0-127/<size>` + 正确 `content-type` + 魔数吻合。

### 5) 三段阴性/阳性对照（缺一不可）
```bash
curl -sS --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code}\n' "$B/zz-<rand>.png"     # 期望 404 <Code>NoSuchKey</Code>
for k in .env config.json appsettings.json; do curl -sS --noproxy '*' -A "$UA" -r 0-2047 -o /dev/null -w "$k %{http_code}\n" "$B/$k"; done
```
- 随机键 `404 NoSuchKey`（不是 403）⇒ 属**对象级放行**，只是键不存在；
- 配置键同样 `404` ⇒ 该桶未泄露配置/凭据（如命中 200，则危害层级要上调）。

## 判据矩阵
| 观察 | 含义 |
|---|---|
| `200 ListBucketResult` | 匿名列举成立（决定性）|
| `403 AccessDenied`（ListBucket）| 桶列举被拒，改走对象级判据（见下）|
| 随机键 `404 NoSuchKey` | 对象级匿名读放行 |
| 随机键 `403 AccessDenied` | 对象级也私有，收手 |
| `?acl` 含 `AllUsers`/`READ` | 根因坐实 |
| `404 NoSuchBucketPolicy` | 无桶策略，靠 ACL 放行（正常现象，非阴性）|

## 常见假阴性 & 边界
- **走代理**：200→403/502/000。一律 `--noproxy '*'`。
- **只测 ListBucket 就下结论**：同族常见「列举被拒、对象可读」（prod 桶即如此），要分两轴测。
- **对象级独立 ACL**：本例 78 个 PDF 的键名可枚举，但对象读取 `403 AccessDenied`（自身受限 ACL，非桶级）——键名泄露 ≠ 内容泄露，要分开报。
- **跨云混淆**：同名 prod 桶实际在 AWS S3 `eu-central-1`，其 `403` 不能用来否定 DO 上的 staging 桶结论。
- **CORS 小项**：无 `access-control-*` 响应头（不代表无漏洞，只是无 CORS 跨域读）。
- **SPA/HTML 兜底**：200 但正文是 HTML ⇒ 不是真对象存储端点。

## 影响与定级
已证实：零凭据枚举全量对象键 + 匿名下载素材（响应含 ETag/LastModified/Size/Owner ID），根因是桶 ACL 授予 `AllUsers READ`。
未证实（勿夸大）：本例未见凭据、配置、用户数据、构建产物；内容为运营图标素材与目录/命名规范。
价值在于：目录结构与命名规范可用于 prod 桶键名猜测与其他资产扩线。定 medium。

## 修复
去掉 ACL 里 `AllUsers READ` 授权，改走预签名 URL / CDN 回源鉴权；对 `?acl`、`?policy` 做外部只读审计。