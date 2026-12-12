# 下载子域前置的 S3 桶匿名可列举 → 安装包 / Internal 测试文件 / 含裸 IP 的 iOS manifest 泄露

## 前置条件
- 目标是「产品下载/分发」型子域（常见命名：download.、dl.、static.、app.），其 DNS 前置到 CDN/WAF，回源为 S3 兼容桶；响应 XML 里 `<Name>` 往往是与子域不同的真实桶名（实测子域 `download.bitradex.ai` → 桶 `download.bitradex.com`）。
- 桶策略/ACL 未限制匿名主体 `s3:ListBucket`（AWS 签名可整体省略）。
- 无需 AK/SK、无需 Cookie/登录态，纯 HTTP 只读即可复现。
- 目标 HTTPS 若经记录代理 MITM，需 `curl -k` / `verify=False`；带一条普通浏览器 UA。

## 请求 / 命令
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# ① 桶根列举（V2 参数，部分前置层只透传带参数的请求）
curl -sk -A "$UA" https://<下载子域>/
curl -sk -A "$UA" "https://<下载子域>/?list-type=2&max-keys=1000"

# ② 直接取列举结果里的 iOS manifest（本类漏洞最有价值的一步）
curl -sk -A "$UA" -o manifest.plist https://<下载子域>/app/IOS/manifest-ip.plist
curl -sk -A "$UA" -o manifest-bk.plist https://<下载子域>/app/IOS/manifest-ip-bk.plist
grep -oE 'https?://[^<]+' manifest*.plist

# ③ 对照组：同厂商其它前置到对象存储的静态域
curl -sk -A "$UA" https://<另一静态子域>/ | grep -oE '<Name>[^<]+|<Key>[^<]+'
```

实测形态（脱敏）：
- `GET /` → HTTP 200 / 8048 B / `application/xml`，`<ListBucketResult><Name>download.bitradex.com</Name>` + 25 个 `<Key>`：`app/BitradeX_latest.apk`、`app/IOS/BitradeX_251113.ipa`（当日构建）、`app/IOS/manifest-ip.plist`、`Internal/test.txt` 等。
- `GET /app/IOS/manifest-ip.plist` → 200 / 1003 B，plist 内 `<key>url</key><string>` 写死**裸 IP** `<RAW_IP>/app/IOS/iPhoneApp.png` 与备用分发域 `<BACKUP_DOMAIN_1>/app/BitradeX_latest.ipa`。
- `GET /app/IOS/manifest-ip-bk.plist` → 200 / 1004 B，指向第二个备用分发域 `<BACKUP_DOMAIN_2>`。
- 对照组 `GET /` → 200 / 202825 B，`<Name>noahex-prod-public</Name>` + 663 个 `<Key>`，全为 `1/currency/*.png`（可列举但不含敏感内容）。

## 判定判据
- 成立：HTTP 200 且响应体含 `<ListBucketResult>`，并有 `<Name>` / `<Key>`（`<IsTruncated>true` 时用 `continuation-token` 翻页）。
- 敏感度升级条件：Key 中出现安装包（`.apk/.ipa`）、`Internal/`、`test`、`manifest*.plist`、`.env/备份` 等字样；manifest 中出现裸 IP 或与主域无关的分发域。
- 证伪：403 `AccessDenied` ⇒ 已收紧；根路径 200 但只回落 SPA 首页 HTML、无 XML ⇒ 不可列举（注意这条假阳性）。

## 常见失败原因
- 404 `NoSuchBucket`：区域端点/桶名不对——先换区域端点或 path-style `https://s3.<region>.amazonaws.com/<bucket>?list-type=2`，不要据此判漏洞不存在。
- 只有 `?list-type=2` 有结果、裸 `/` 被 CDN 重写：属前置层行为，换参数即可。
- 对象带 public-read ACL 但 ListBucket 关闭：列不动时按已知/猜测的 Key 逐条 HEAD/GET 试读。
- WAF 按 UA/频率拦：换真实浏览器 UA、降速；根路径 403 时先试一个确定存在的 Key 区分"桶私有"与"边缘拦"。

## 影响面与延伸
- 直接暴露客户端制品（含当日构建）、内部测试文件，可做前端逆向 / 供应链与签名审计的入口。
- `manifest.plist` 中的裸 IP 与备用分发域是 **CDN/CF 回源候选**：可用于源站直连、绕过边缘策略；但这些主机属授权范围外，只能作为泄露证据记录，不得对其主动发请求。
- 与本产品生产桶条目（`bitradex-prod-public` / `noahex-prod-public` 匿名列举，泄露用户日志包/资金表）互相独立：本条针对**下载桶**，单独危害 low；两条合起来说明"该厂商所有前置到对象存储的子域都未收紧 ListBucket"，属配置面系统性问题。

## 验证边界
本次仅做无危害只读：列桶 + 取两个 KB 级 manifest 文档；未下载 APK/IPA，未对泄露出的裸 IP/备用域发起任何请求。