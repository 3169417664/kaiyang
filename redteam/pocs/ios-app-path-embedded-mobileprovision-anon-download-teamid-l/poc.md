# 分发站 /app/embedded.mobileprovision 匿名可下载 → 第三方企业 TeamID / bundle id / 分发证书泄露

## 适用面 / 前置条件

- iOS 应用分发站（988 商店、TestFlight 替身、白标 App 下载页），静态文件与业务同域或独立分发域。
- 描述文件放在固定路径，常见：`/app/embedded.mobileprovision`、`/ios/embedded.mobileprovision`、
  `/download/embedded.mobileprovision`、与 `<app>.ipa` 同目录。
- **无需任何凭据 / 无 Cookie**。

## Step 1｜匿名直取

```bash
curl -sS --noproxy '*' -D - -o profile.mobileprovision \
  'https://<DIST_HOST>/app/embedded.mobileprovision'
# HTTP/1.1 200 OK
# Content-Type: application/octet-stream
# Content-Length: 12319
```

## Step 2｜目录对照（区分「配置不当」与「目录开放」）

```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' 'https://<DIST_HOST>/app/'
# 403 Forbidden  ← 目录禁止列举，但具体对象可匿名读 = 典型的静态站配置不当
```

这一步必须留档：如果 `/app/` 返回 200 + 目录索引，性质是目录浏览；403 则说明只有已知路径可取，
报告措辞要相应收敛。

## Step 3｜解析（mobileprovision 是 CMS/PKCS#7 封装，内嵌 XML plist）

```python
import plistlib
data = open("profile.mobileprovision", "rb").read()
i = data.find(b"<?xml")
j = data.find(b"</plist>") + len(b"</plist>")
pl = plistlib.loads(data[i:j])

p = pl["Entitlements"]
print("Name               :", pl.get("Name"))
print("AppIDName          :", pl.get("AppIDName"))
print("TeamIdentifier     :", pl.get("TeamIdentifier"))
print("AppIDPrefix        :", pl.get("ApplicationIdentifierPrefix"))
print("ExpirationDate     :", pl.get("ExpirationDate"))
print("ProvisionsAllDevices:", pl.get("ProvisionsAllDevices"))   # True = 企业 In-House
print("application-identifier:", p.get("application-identifier"))
print("get-task-allow     :", p.get("get-task-allow"))
print("certs              :", len(pl.get("DeveloperCertificates", [])), "DER")
```

关键字段含义：
- `ProvisionsAllDevices=True` + `Name` 含 `InHouse` → 企业内部分发文件（不走上架审核）；
- `TeamIdentifier` / `ApplicationIdentifierPrefix` → 客户 Apple 开发者团队身份；
- `application-identifier` → 真实的 `<TEAMID>.<bundle id>`；
- `DeveloperCertificates` → **只有证书（公钥）**。

## 判定成立

1. 匿名 GET 返回 200 + `application/octet-stream` + 10–20KB 二进制；
2. 能解析出 `TeamIdentifier` 与非空的 `Name`；
3. `/app/` 目录返回 403（排除目录浏览，定性为单对象配置不当）。

## 定级注意（别越界）

- 描述文件**不含私钥**，只有分发证书公钥 → 不能重签 IPA、不能伪造可安装包。
  把它写成「可伪造企业签名/可下发恶意 App」是错误结论。
- 实际影响：第三方客户（企业客户）身份与分发标识暴露、遗留/过期分发材料公开、
  可结合 bundle id 反查 App 与后端域名。
- 升级条件：同站还能匿名取到 `.p12` / `.cer` 私钥、或签名服务接口可调用。

## 常见失败原因

- 403/404：路径名不对，去 iOS 下载页的 `itms-services://?action=download-manifest&url=` 里的
  plist 找真实路径，或枚举 `<app>.ipa` 同目录。
- 返回 HTML（几百字节、text/html）：命中了 SPA 兜底或 CDN 错误页，检查 `Content-Type`/长度，别当成 200 就收。
- 拿到的文件解析不出 plist：可能是纯 XML plist（新版）或文件被截断；先看开头是 `<?xml` 还是
  `0x30 0x82`（DER/CMS 签名封装），两种都要兼容。
- 对象存储场景：`ListBucket` 403 不等于对象不可读，public-read 的对象仍可 GET（见 S3 匿名读相关条目）。
- 执行机有 TUN/全局代理：必须 `--noproxy '*'`，否则拿到的是代理拦截页。

## 修复建议（给报告用）

- 描述文件及 IPA 走鉴权下载（签名 URL、短 TTL），不要放公开静态目录；
- 目录虽已禁列仍应移除无关历史制品，过期 profile 及时下线；
- 企业分发证书/描述文件按客户隔离，避免共用同一分发域。