# 交易所 Android 更新链缺失完整性校验（Flutter / url_launcher 型）

## 0. 这类漏洞的形态（先对号）
客户端"强制更新"通常由服务端返回 `{version, content, url, [signature/hash]}`，客户端判断版本落后就弹窗。
形成漏洞需要同时满足：
- a) 服务端把 `url`（甚至整个 JSON）以**匿名**、可被第三方影响的方式下发；
- b) 客户端对 `url` **不做** scheme/host 白名单、不跟随/限制重定向；
- c) 客户端对下载包**不做** sha/md5/签名/包名比对（或字段根本没被反序列化）；
- d) 无 pinning / 只依赖系统 TLS，且 App 自带安装能力或把 URL 直接交给系统 Intent。
本条目即 a~d 全中的实例（basekx v3.1.2）。

## 1. 前置条件
- 官方 APK（官网/官方 CDN 直链；本目标由更新接口自己给出，可先匿名取接口再说，不必先下包）
- `pip install androguard`（实测 4.1.4）；Flutter 包需 blutter 产出 `blutter_out/asm/*.dart` 与 `pp.txt`
- 零凭据；所有请求 `--noproxy '*'`（执行机挂系统/TUN 代理会被改写 TLS 或剥头，出假阴性）
- 严格只读：**不下载 APK、不安装、不触发更新**（触发即对全体用户产生真实跳转，超 RoE）

## 2. 取更新元数据（匿名，1 发）
```bash
curl -sS --noproxy '*' -D - \
  'https://<主机>/uc/p/app/version?platform=android&language=zh'
```
本目标实测回显（HTTP/2 200 application/json）：
```json
{"code":0,"msg":"success","data":{
  "focommand execution validation":false,
  "superSignUrl":"",
  "version":"3.1.2",
  "content":"...",
  "url":"https://<cdn>/<id>.apk"}}
```
判据：无 Cookie/Authorization 也返回可执行的 `url`；`superSignUrl` 为空串（签名校验材料本身缺失）。
注意：不同站点的 App 基址来自线路配置 `apiHost`，主站域名不通时改打线路主机（`/uc/p/app/version` 路径不变）。

## 3. 证明客户端"根本没校验"（关键，别只看服务端字段）
Flutter AOT 包先 blutter：
```bash
unzip -o <pkg>.apk -d apk
blutter apk/lib/arm64-v8a/libapp.so -o blutter_out     # 产出 asm/*.dart + pp.txt
grep -rn 'superSignUrl' blutter_out/asm                # 本目标：0 命中
grep -rn 'AppUpdate' blutter_out/asm | head
```
更新模型的 fromJson（本目标 `biz/models/global/http/global_app_update_model.dart`）只读四键：
`focommand execution validation`(bool?, 默认 false) / `version`(String?, 默认 "1.0.0") /
`content`(String?, 默认 "") / `url`(String?, 默认 "")。
→ 没有 md5 / sha / sha256 / packageName / signature / certFingerprint 任何一个；`superSignUrl` 服务端有、客户端不读。

⚠️ 失败常见原因：
- 只 grep 服务端返回 JSON 就下结论 → 服务端有字段 ≠ 客户端校验（反向也可能：字段在但默认值被忽略）。必须落到客户端反序列化点。
- blutter 漏串（AOT 字符串可能被复用/内联）→ 同时看 `pp.txt` 与 Dart 还原出的 .dart 文件，或改为在 `_$XxxFromJson` 里逐个键核对。
- 用了 release 前的旧包版本，字段已变。

## 4. 证明 URL 直进系统 Intent（无白名单）
在更新弹窗 widget（本目标 `views/dialog/update_app_dialog.dart`，按钮闭包位于 asm 函数 `0xb24058`）看逻辑：
```
LoadField url
  -> 判 String.length != 0
  -> Uri::parse(url)
  -> url_launcher::launchUrl(url)        // 系统 ACTION_VIEW / 默认浏览器
```
同文件**没有** `startsWith("http")`、没有 host/scheme 白名单、没有 redirect 控制。
对照：同 App 的 banner 跳转（`home_body_widget.dart`）反而有 http/https 限制 —— 说明不是平台限制，是本模块漏做。
判据：`url` 可写 `https://attacker/...`、`http://...`、`intent://...`（视 launchUrl 实现）、任意短链/302。

## 5. 证明无安装期兜底
```bash
# androguard AXMLPrinter 解出 AndroidManifest.xml
python3 -c "from androguard.core.apk import APK; print(APK('<pkg>.apk').get_permissions())"
```
本目标结果：
- 无 `REQUEST_INSTALL_PACKAGES`；无 DownloadManager / PackageInstaller / open_file 业务调用（唯一 `getApkContentsSigners` 属 androidx.browser 的 PackageIdentityUtils）
- `targetSdkVersion=35`、`minSdkVersion=24`、`usesCleartextTraffic=true`、`debuggable=false`、`allowBackup=false`、`res/xml` 无 networkSecurityConfig
- 全 asm grep `badCertificateCallback|SecurityContext|onBadCertificate|validateCertificate|CertificatePinner|publicKeyHashes|ssl_pinning` → 0 命中
→ 无 pinning，唯一保护是到 API 主机的系统 TLS（targetSdk 35 默认不信任用户 CA，但系统级 CA/服务端被控即穿）。

## 6. 供应链侧的"二次确认"：官方包签名不连续
同一产品的两次构建，META-INF/*.RSA 的 sha256 不同、包名也不同（本目标：`b7d8b193175a91f6…` vs `4b16d8f90c70002b…`）。
含义：不存在"Android 安装期按包名+签名拦截"的兜底；用户装到的必然是"另一个包"。
（判据写法：这是削弱项，不是主判据，主判据仍是 3+4。）

## 7. 危害与利用路径（写报告用）
- 路径 A：控制更新响应 —— 线路域/更新域接管、服务端被篡改、CDN 缓存投毒（若前置缓存不按 Vary/Origin 分键）
- 路径 B：on-path MITM —— 设备信任的系统级 CA（企业 MDM/恶意根证书/运营商）
- 效果：全体用户看到品牌一致的"必须更新"弹窗 → 点"更新"打开任意 URL（钓鱼页/仿冒站）或任意 APK（若用户手动允许安装，或走系统浏览器下载器）
- 边界：App 自身无安装能力（无 REQUEST_INSTALL_PACKAGES），因此"静默安装"不成立；应表述为"任意跳转 + 引导安装"，不要写成"客户端 RCE"。

## 8. 判定清单（逐条打勾才算成立）
[ ] 匿名可取的更新响应里有可执行 url（并记录 X-Cache/是否可缓存）
[ ] 客户端反序列化键集合里没有 hash/签名/包名字段（0 命中）
[ ] 按钮闭包只有 length!=0 → Uri.parse → launchUrl（0 处 host 白名单）
[ ] manifest 无 REQUEST_INSTALL_PACKAGES / 无 networkSecurityConfig
[ ] 全 asm 无证书回调/pinning
[ ] 未做任何动态下载/安装（报告里明写这是静态确证）

## 9. 阴性/常见误判
- 服务端 JSON 里有 `md5`/`sign` 字段就判"有校验" → 错，必须确认客户端读并比对。
- 客户端有 `startsWith("http")` 就判"安全" → 不够，任意外域 http 仍可钓鱼/篡改。
- `url_launcher` 打不开 APK 就说"无影响" → 跳转钓鱼页与浏览器下载仍需计入危害；危害面按"任意跳转"表述。