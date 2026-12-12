# 移动端分发桶匿名 ListBucket → 安装包清单 + 内部目录 + OTA manifest 横向扩面

> 同源技术见 `s3-bucket-anonymous-listbucket-full-inventory-admin-export-a`（通用 dump/翻页/写探针脚本）。
> 本条补的是**分发桶**这一特定场景：桶小、无用户数据，但清单本身即是侦察资产。

## 一、适用面与前置
- 品牌下的分发域：`download.<brand>.<tld>` / `dl.` / `get.` / `appdownload.` / `file.`，常见多 TLD 并存（`.ai` `.co` `.com`）。
- 该域 CNAME 到 S3（或 S3 兼容桶），**根路径直接回源桶根**。
- 桶策略对匿名 Principal 放开 `s3:ListBucket`（实测常连同 `s3:GetObject`）。
- 无需凭据、签名、Referer、特殊 UA；Cloudflare 前置也能穿过（回源到桶）。
- 与「仅 GetObject 公开读」的区别：那种桶 `GET /?list-type=2` 返回 403 AccessDenied，必须先猜对象键。

## 二、三入口同桶判定
同一品牌常把同一物理桶挂到多个 TLD/子域（CDN 多域回源同一 origin），逐个试：

```bash
for h in download.<brand>.ai download.<brand>.co download.<brand>.com; do
  curl -sk --noproxy '*' -w " | %{http_code} %{size_download}B\n" \
       -o /tmp/l.xml "https://$h/?list-type=2"
  grep -oE '<Name>[^<]*'      /tmp/l.xml
  grep -oE '<KeyCount>[^<]*'  /tmp/l.xml
done
```

判据：全部 200 + `application/xml`，且 `<Name>` 完全一致、`<KeyCount>` 一致 ⇒ **多域同桶**。
报告里写"三入口同桶"比写"某域名可列"更有说服力，也说明策略是桶级而非域级。

## 三、取清单（小桶一页取完）
实测桶 `KeyCount=25`、`IsTruncated=false`，单次请求即全量，无需 marker 翻页：

```bash
H=https://download.<brand>.ai
curl -sk --noproxy '*' "$H/?list-type=2&max-keys=1000" -o list.xml
grep -oE '<Name>[^<]*|<KeyCount>[^<]*|<IsTruncated>[^<]*' list.xml
grep -oE '<Key>[^<]*' list.xml | sed 's#<Key>##'

# 定向列内部目录（本场景最高价值的一步）
curl -sk --noproxy '*' "$H/?list-type=2&prefix=Internal/"
```

清单里的典型对象构成（实测形态）：

| 键 | 说明 |
|---|---|
| `app/<Pkg>_latest.apk` | Android 安装包，单包可达 283 MB |
| `app/<Pkg>_latest.ipa` | iOS 安装包 |
| `app/IOS/manifest-*.plist` | iOS OTA manifest（多份，含 IP 直连版/备份版） |
| `app/IOS/*.mobileconfig` | Apple 签名描述文件 |
| `*.txt` / 证书验证文件 | 域名/推送/证书校验用 |
| `Internal/` | 内部制品/测试目录（`__init__.py`、`test.txt`、`testfile.txt`） |

## 四、证明可读（不批量下载）
```bash
curl -skI --noproxy '*' "$H/app/<Pkg>_latest.apk"
#   HTTP/2 200, content-length: 283514448, accept-ranges: bytes, etag: "<hex>-34"

curl -sk --noproxy '*' -r 0-3 "$H/app/<Pkg>_latest.apk" | xxd
#   50 4B 03 04 = PK.. = zip 系（apk/ipa/aab 皆是）
```
`accept-ranges: bytes` 顺带说明可用 Range 只抽 `AndroidManifest.xml` / `classes*.dex` / `assets/` 做前端与协议逆向，不必下整包。

## 五、OTA manifest：分发桶最值钱的横向线索
iOS OTA 的 `itms-services://` manifest 是 plist，里面写死安装包与外链图片的绝对 URL：

```bash
curl -sk --noproxy '*' "$H/app/IOS/manifest-ip.plist" -o m.plist
grep -aE '<key>(url|software-package|display-image)</key>|<string>https?://' m.plist
```

实测从中拿到：
- `software-package` → **备用分发域**（与应用/主站不同的另一个 brand 域）上的同名 ipa；
- `display-image` → **裸 IP** 直连路径。

价值与用法：
1. 备用分发域/裸 IP 是主站 CDN 之外的第二、第三条入口，范围允许时逐个按同一手法试 `/?list-type=2`（同团队常复用同一套桶策略）。
2. 裸 IP 上常有非 CDN 前置的源站指纹（Server/证书 SAN/同 IP 旁站）。
3. manifest 的多份备份（`*-bk.plist`）可能引用第三方 IPA 托管域，说明分发出租情况。
4. **注意范围**：这些是线索，未在授权范围内不得探测，报告里标"范围外、未探测"。

## 六、判据（必须三条同时满足）
```
HTTP/1.1 200
Content-Type: application/xml
<?xml version="1.0" encoding="UTF-8"?><ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/"><Name>...
```
- 只看 200 **必踩假阳性**：S3/静态托管站会把任意路径回落成 SPA 首页（200 + text/html）。
- 只看 body 长度也不可靠，不同 CDN 会补/删空白。
- 对象级可读性用 `HEAD` 的 `content-length` + `etag` 证明，别拿列表成功代替下载成功。

## 七、常见失败原因
- **403 AccessDenied**：桶在但 ListBucket 被拒。改试 `/?prefix=`、`/?delimiter=/`、`/?acl`、`/?versions`；全 403 只说明"不可列举"，转 GetObject 路线（从 APK/IPA/前端 bundle 里 grep 对象键与桶端点）。
- **200 但 body 是 HTML**：SPA 回落，直接排除。
- **301/307**：http→https 或补尾斜杠，跟 `-L`。
- **本机有 HTTP 代理**：S3 域常被中间层改写导致误判，一律 `curl --noproxy '*'`。
- **Cloudflare 拦截/444/验证码**：换同桶 AWS 原生端点 `<bucket>.s3.<region>.amazonaws.com` 直连通常立刻通；桶名与 region 从 APK/IPA 里 grep `*.s3[.-]<region>.amazonaws.com`。
- **键含空格/中文**：先 URL 编码。
- **多 TLD 有的通有的不通**：DNS/CDN 配置差异，逐个记录，别用单个域失败否定整桶。

## 八、影响面与定级口径
- 已证：匿名**列举 + 逐字节读取**分发桶全部对象 ⇒ 完整测绘安装包版本号与发布时间线、OTA 配置、内部制品目录线索。
- 未证/不计入：本轮对该桶全量对象做凭据/私钥 grep **零命中**（AKIA/ASIA/LTAI/SECRET/private_key/BEGIN *PRIVATE*/jwt/hmac/jdbc:/mongodb/password），因此定级 **low**（信息泄露、侦察面），不得夸大为凭据泄露。
- **写权限另测**：匿名可读 ≠ 可写。同族桶 PUT 探针 403 + 回读 404（只读数据面）。若该桶确认可写，因 `Internal/` 与 OTA manifest 同桶共用，`manifest`/`mobileconfig` 可被替换 ⇒ 供应链投毒，可升级为 critical；**未验证前只能作为风险陈述**。
- 报告写法：分"已证实（可列+可读+清单内容+manifest 外链）"与"未验证（写权限/投毒/备用主机是否同策略）"两栏，避免混写。

## 九、纪律
只做清单获取与 `HEAD`/`Range 0-3` 抽样证明；不批量下载安装包与内部制品；manifest 里的备用域与裸 IP 属范围外线索，未获授权不探测；报告中客户名与无关资产名按需脱敏。
