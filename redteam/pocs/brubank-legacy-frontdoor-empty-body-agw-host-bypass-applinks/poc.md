# 复现记录：Front Door 吞正文导致 App Links/AASA 验证链断裂 → 源站 Host 直连取回验证物与整站

## 结论
- 公网 `legacy.<TARGET>` 经 Azure Front Door 时，**所有非根路径一律 `200` + `content-length: 0`**（带扩展名的路径为 `404`，AASA 直接断连），站点正文被前置规则整体吞掉。
- 直接后果不是「站点下线」，而是**深链验证链断裂**：`/.well-known/assetlinks.json` 公网 404、AASA 公网断连、`/app/*` 页面为空体（页面里的 `window.location = "brubank://"+path` 跳转不会执行）。Android autoVerify 与 iOS universal link 在公网 legacy 域全部失效，真机不会自动接管，链接落入未验证选择器。
- 以 `Host: legacy.<TARGET>` 直连源站 Azure Application Gateway `<ORIGIN_IP>`，AGW 按 vhost 路由到后端 App Service（`<后端>.azurewebsites.net`，默认域亦直连可达），可匿名取回：
  - `/.well-known/assetlinks.json`（2.3KB，7 条 target：`com.brubank.development|qa|qadesa|staging|homo|preproduction` 共用开发指纹 `1E:6B:DD:…:11:36`，生产 `com.brubank` → `73:80:E0:…:E9:F4`）
  - `/.well-known/apple-app-site-association`（692B，Team ID `3ZP88Z88Z4` + 5 个 ios bundle，`paths: ["/app/*"]`）
  - 完整旧版 Next.js 站点：首页约 80KB、`/_next` 构建 JS、品牌 404 页
- **交叉验证**：本地生产 APK 内签名证书的 SHA-256 与 assetlinks 生产指纹逐字节一致 → 验证物真实有效，不是占位/测试值。
- 附带面：Kudu 控制面 401（`/.well-known/security.txt` 为空）。

## 判据（缺一不可）
1. **边缘侧为空体**：走公网 FD 时 `200` + `content-length: 0`，正文 0 字节（对照，用于归因）。
2. **源站侧非空且有后端头**：同一路径带 Host 打源站，非空 HTML/JSON，响应头含 `ARRAffinity: <后端>.azurewebsites.net`（或 `x-source: bb` 一类后端自有头）。
3. **自有验证物可读且真实**：验证物在源站 `200` 合法 JSON，公网同路径 404/断连；生产指纹与真实 APK 证书一致。

> 单一「200 + CL:0」只能说明边缘行为，不能证明站点内容存在；只看到公网 404 也不能断言「没配 App Links」。

## 原始请求 / 回显

### 1) 公网 FD：深链页空体（对照）
```
GET /app/login/123456 HTTP/2
Host: legacy.<TARGET>

HTTP/2 200
x-source: bb
x-cache: CONFIG_NOCACHE
content-length: 0
```
空体意味着页面内 `window.location = "brubank://"+path` 不会执行，深链永不触发。

### 2) 公网 FD：验证物不可达
```
GET /.well-known/assetlinks.json HTTP/2
Host: legacy.<TARGET>

HTTP/2 404
x-source: bb
content-length: 0
```
（AASA 同域直接连接中断）

### 3) 源站 AGW + Host：Android 验证物（200 / 2347B）
```
GET /.well-known/assetlinks.json HTTP/2
Host: legacy.<TARGET>
# 目标 https://<ORIGIN_IP>

HTTP/2 200  len=2347
ARRAffinity=<后端>.azurewebsites.net
```
结构（7 条，均 `relation=["delegate_permission/common.handle_all_urls"]`）：
```
package_name com.brubank.development   → 1E:6B:DD:CD:...:06:B8:11:36
package_name com.brubank.qa            → 1E:6B:DD:CD:...:06:B8:11:36
package_name com.brubank.qadesa        → 1E:6B:DD:CD:...:06:B8:11:36
package_name com.brubank.staging       → 1E:6B:DD:CD:...:06:B8:11:36
package_name com.brubank.homo          → 1E:6B:DD:CD:...:06:B8:11:36
package_name com.brubank.preproduction → 1E:6B:DD:CD:...:06:B8:11:36
package_name com.brubank               → 73:80:E0:4A:...:C9:12:E9:F4
```

### 4) 源站 AGW + Host：iOS 验证物（200 / 692B）
```
GET /.well-known/apple-app-site-association HTTP/2
Host: legacy.<TARGET>

HTTP/2 200  len=692
content-type: application/json
```
```json
{"applinks":{"apps":[],"details":[
 {"appID":"3ZP88Z88Z4.com.brubank.ios","paths":["/app/*"]},
 {"appID":"3ZP88Z88Z4.com.brubank.ios-Development","paths":["/app/*"]},
 {"appID":"3ZP88Z88Z4.com.brubank.ios-QA","paths":["/app/*"]},
 {"appID":"3ZP88Z88Z4.com.brubank.ios-QADesa","paths":["/app/*"]},
 {"appID":"3ZP88Z88Z4.com.brubank.ios-Staging","paths":["/app/*"]}]}}
```

### 5) 源站深链中间页（证明内容存在）
```
GET /app/login/123456 HTTP/2
Host: legacy.<TARGET>
# 目标 https://<ORIGIN_IP>

HTTP/2 200  len=12302
ARRAffinity=<后端>.azurewebsites.net
body=<!DOCTYPE html>... window.location = "brubank://"+path
```

### 6) 指纹交叉验证（本地 APK）
```
openssl pkcs7 -in META-INF/BNDLTOOL.RSA -print_certs | openssl x509 -noout -fingerprint -sha256
SHA256 Fingerprint=73:80:E0:4A:50:F7:81:C6:61:86:4C:17:7B:2C:51:AA:98:C0:B5:01:83:BF:CE:46:66:64:6D:E7:C9:12:E9:F4
```
与 assetlinks 生产条目逐字节相同。

## 前置条件
- 能访问源站 `<ORIGIN_IP>:443`（经 MITM 代理亦可，但须 `--noproxy '*'`）。
- 无需任何凭据 / 会话 / 验证码。
- 请求 URL 指向源站，Host 写业务子域；直接打 `https://legacy.<TARGET>` 会回到 FD。

## 影响与边界
- **验证链断裂**：真机不在公网 legacy 域自动接管，链接落入未验证选择器（浏览器或已装第三方 App 可抢）。
- **可仿冒接管**：攻击者已握有全部包名 + 生产指纹 + TeamID + 5 个 bundle。用同名包 + 同私钥签名（或直接用 6 个开发槽位共用的已验证开发证书）即可构造通过系统校验的仿冒 App，接管 `/app/*` 登录/恢复深链。
- **槽位暴露**：staging/qa/qadesa/homo/preproduction 与生产共用同一 assetlinks，且无主机名限制，便于在预热库演练后再打生产。
- **附带面**：Kudu 控制面 401（可后续爆破/凭据复用）；旧站 `_next` 构建 JS 可用于前端逆向（API 契约、深链 scheme、环境常量）。
- 边界：仅信息暴露，未取得主机权限；Kudu 与源站是否可写需另行实测。

## 失败/误判常见原因
- 未 `--noproxy '*'`：代理按 Host 分流或返回代理页 → 假 200 / 假 404（本类第一误报源）。
- 只改 Host 头但 URL 仍写 `legacy.<TARGET>` → 仍打到 Front Door，恒 CL:0。
- 只打裸 IP 不带 Host → AGW 默认后端 404，误判「站点不存在」。
- 用带扩展名路径做基线（FD 对这类直接 404）→ 对照应选无扩展名的深链路径。
- 公网见 404 就判「未配置 App Links」，不去源站复核。
- 未与真实 APK 证书交叉验证指纹就断言可仿冒。

## 关联条目
- 同源站 AGW 的通用直连手法与判据：`azure-front-door-origin-direct-connect-endpointeast-shared-a`
- 同源站前缀白名单遮蔽 + 后端式 404 枚举：`brubank-business-payments-readiness-agw-host-bypass-info-lea`
- 同源站 consent 服务（同一 Host 直连手法）：`brubank-consent-confirmation-dni-customer-existence-oracle`