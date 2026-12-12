# 同族博彩站群 /hall/api/backstage/upload —— Upload-Business-Id: KYC_HIP 分支写入实名凭证私有目录 + STS V4 预签名读 URL

## 家族与实例矩阵（同一 handler、同一缺陷，三个租户）

| # | siteCode | 网关 api_domain | 前提 | 预签名回读直证 |
|---|---|---|---|---|
| 1 | 3723 | https://www0116svipsnakak.wasfs.vip | 需先 getFastLogin 拿 guest 会话（公开静态 token 即可） | 是：200/image/png，md5 一致 |
| 2 | 1386 | https://a13g05s9.gbhhdjsym071508.cc | **零凭据**（token 头删除；连 guest 会话都不需要） | 未做（当时未向任何第三方 OSS/STS 域发请求），写入结论依据 `code:1` + `serverDir` |
| 3 | **2860** | **https://js.pk177.win**（主站 https://pk177.win） | **零凭据**（token 头与 x-object-id 头整字段不发送，无 Cookie/无会话） | **是：预签名 GET 200，Content-Length 与投递一致、ETag/Content-MD5 均等于投递物 md5；同 key 去签名 403** |

## 适用条件
- 目标是同族博彩站群**同后端的 /hall/api 网关**（响应头带 `x-env-go-biz-*`）；主站前端域直打 `/hall/api/*` 多为 SPA 404 / 310B 假阴性。
- 一个**合法图片**（服务端做真实图片解析 + MIME/格式校验，非任意文件写）：2860 用 75B 1x1 PNG 即可，1386 用 5591B，3723 用 66B。
- 2860 侧需带 20+ 设备指纹头集与 `siteCode: 2860` / `domain: pk177.win` / `platformType: 5` / `currency: PKR` / `x-version: 7.6.53`；但 `token` 头与 `x-object-id` 头可以不发送。
- `Upload-Business-Id` 必须在白名单内（`KYC_HIP` 已在三实例全部实测受理）。

## 复现（2860 零凭据实例，可直接照抄）
```
POST /hall/api/backstage/upload HTTP/2
Host: js.pk177.win
siteCode: 2860
domain: pk177.win
platformType: 5
language: en
currency: PKR
x-version: 7.6.53
x-request-id: <uuid>
timestamp: <ms>
browserfingerid: <32hex>
devicetype: PC_Windows
device: <uuid>
deviceModel: Windows
operatingSystem: Windows
browserType: Chrome
Image-Validation-Mode: loose
Upload-Business-Id: KYC_HIP
Content-Type: multipart/form-data; boundary=xxx
（token 头与 x-object-id 头：整字段不发送；无 Cookie、无会话）

--xxx
Content-Disposition: form-data; name="uploadfile"; filename="qa76406.png"
Content-Type: image/png

<75B 1x1 PNG，md5=1cc4f06194f58d2a676eba8496d9ee53>
--xxx--
```
→ `HTTP 200 / 426B`，响应头 `x-env-go-biz-backstage: 0`
```json
{"code":1,"msg":"返回成功","time":1794374032,"data":{"url":"{$WG_BUCKET_SITE$}/siteadmin/private/kyc/hip/3e079d583699fa083bbe5ce29baaa67d.png?x-oss-credential=<REDACTED>/20261111/ap-southeast-1/oss/aliyun_v4_request&x-oss-date=20261111T051352Z&x-oss-expires=3600&x-oss-signature=<REDACTED>&x-oss-signature-version=OSS4-HMAC-SHA256"}}
```
> 回吐的 `x-oss-credential` 内含 STS AccessKeyId 与 region（2860 实测为 `ap-southeast-1`），属标识符泄露，密钥本身未泄露；密钥值已脱敏，勿回填。

## 判据（四步闭环）
1. **受理**：`200` + `x-env-go-biz-backstage: 0` + `code:1` + `data.url` 含 `siteadmin/private/kyc/hip/` 与 `x-oss-signature-version=OSS4-HMAC-SHA256`。
2. **真实落盘直证**：把未渲染占位符 `{$WG_BUCKET_SITE$}` 换成该租户真实桶域（2860 = `0kxzw8-2860-ppp.oss-accelerate.aliyuncs.com`），对 `data.url` 原样 GET（不带 Authorization / Cookie）→ `200` / `Content-Type: image/png` / `Content-Length` 等于投递字节 / `ETag` 与 `x-oss-meta-oss3-content-md5` 均等于投递物 md5 / `Server: AliyunOSS`。
3. **私有性对照**：同 key 去掉全部签名参数 GET → `403 <Code>AccessDenied</Code> You do not have read permission on this object` ⇒ 目录私有读控制，预签名 URL 是唯一公网读通道。
4. **白名单分叉**：把 `Upload-Business-Id` 换成自造值（2860 实测 `qa76406test` 与 `ORDER`）→ `200 / 108B` `{"errorCode":4112402,"code":402,"msg":"Operaten failed, please contact customer service"}` ⇒ `KYC_HIP` 是白名单内合法值，受理由 biz-id 精确驱动，非通配伪造。

## 影响与边界（如实）
- **成立**：零认证身份可写入**生产阿里云 OSS 的实名 KYC 凭证私有目录**，并取得该私有对象的 1 小时 STS V4 预签名读链。
- **不成立（勿夸大）**：不能列桶、不能读取或覆盖他人对象（服务端 key 为随机 md5 名，不可预测）；handler 对图片做真实解析，非任意文件写；本条不含任何入金/出款动作，也不代表凭证会被审核采信。

## 失败时的常见原因
| 现象 | 原因 / 处置 |
|---|---|
| `200` / 90~108B / `4112402` + `code:402` | `Upload-Business-Id` 缺失或不在白名单；换 `KYC_HIP` |
| `41050 操作失败` / `41050 格式不符` | 载体错：必须真 `multipart/form-data` + boundary，字段名必须精确 `uploadfile`；JSON 体或 `file/uploadFile/img` 全是假阴性；内容必须能过真实图片解析 |
| `410099 当前设备已被登出` | `token` 头填了随机假值 → 本 handler 不认 token，整字段删掉 |
| `404 / 9B` 且无 `x-env-*` 头 | action 名错，或该 siteCode 未挂载；先跑随机 action 基线排除"统一伪造 200" |
| 回读 `403` | 签名过期（`x-oss-expires=3600`，须即时回读）或桶域替换错 |
| 回读 `404 NoSuchKey` | `{$WG_BUCKET_SITE$}` 未替换成正确租户桶域 |
| 解密乱码（chipher 通道） | `k1 = md5(gtoken + md5(gtoken))[2:18]`，`gtoken` 必须取自同 siteCode 的 `getSysInfo`；AES-128-CBC / ZeroPadding / `IV=5421698523412578` |

## 复用要点
- 打点顺序：先 `getSysInfo` 取静态 token（仅用于 chipher 解密，不参与鉴权）→ 若 `getFastLogin` 能拿 guest 会话就走 3723 版；拿不到就直接零凭据发（1386/2860 已证）。
- `Upload-Business-Id` 白名单优先枚举：`claim` / `publicityPlaza` / `KYC_HIP` / `ORDER` …
- 桶域名模式：`<8hex>-<siteCode>-ppp.oss-accelerate.aliyuncs.com`（2860 = `0kxzw8-2860-ppp`，1386 = `glg2ra-1386-ppp`）。
- 同 handler 仅换 `Upload-Business-Id` 即落到不同 OSS 目录与不同读控制（claim 分支写公有桶、公网匿名可读；KYC_HIP 分支写私有目录 + 预签名）。

## 3723 实例补充：guest 会话版与 certify 族挂载不一致
- 取站点公开游客静态 token：`GET /hall/api/gohal/getSysInfo?siteCode=3723` → `POST /hall/api/member/getFastLogin` 以该 token 作会员凭据得 guest member 会话（`username=<idx>`，`platfromid=guest_*`）。
- chipher 通道 `K1 = md5(token + md5(token))[2:18]`，AES-128-CBC / ZeroPadding，`IV=5421698523412578`。
- 辅助观察（同 target）：`POST /hall/api/finance/certify/payBindCardV2` 在零凭据下不返统一身份门 `41050`，而是被 `withdrawPassword` 字段驱动落到提现口令校验层 `errorCode:4105423`；删除该字段回落 `41050`。同族 `cashV3` 携同一口令字段恒被 `41050`「试玩账号无权限」挡住 ⇒ certify 族内写面鉴权挂载不一致，值得续打。