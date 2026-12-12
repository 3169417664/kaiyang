# 白标博彩 SaaS 大厅 /hall 三处 multipart 上传接口零 token 匿名写 OSS

> 同栈姊妹条目：`hall-finance-upload-presigned-urls-anon-oss-put`（id=1328，/hall/api/finance/upload/presigned/urls 匿名签发私有桶 presigned PUT，可写不可读）、`hall-backstage-upload-claim-anon-public-oss-write`（id=1340，/hall/api/backstage/upload + Upload-Business-Id: claim → 公开 claim/upload/）。
> 本条覆盖 **multipart 直传**：服务端自己落盘，其中两条落**公开可读**前缀（pay/、feedback/upload/），一条落私有目录并回吐长期 AK 签名 URL。

## 0. 前置条件

- 入口是白标大厅的数字子域（如 `9.<brand>.com`）或运营方 api_domain（如 `8cc003.com`）的 `/hall` 网关，多租户，靠请求头 `siteCode: <租户号>` 选站。
- **完全不需要账号 / Cookie / token / sign**。带上随机 token 反而被设备态拦（410099）；不带 token 走「游客回落」分支，服务端给出共享游客身份 `useridx`（2636 实测 624863326，2288 实测 897658697）。
- 需要两个公开常量：
  - `siteCode`：`curl -s https://<lobby-host>/cocos/config_data.json`（AES-128-ECB，key=`thanks,pig4cloud`，PKCS7）解出，或首页 bundle grep，或从静态资源 URL 的 `<bucket>-<siteCode>-ppp` 段取。
  - `staticToken`：前端 bundle（`commonChunk.*.js` / `chunk-closure-startup.*.js`）里 grep `staticToken`，属公开常量，不是用户凭据；不带也等价。
- 公共查询参数必须齐：`currency=USDT&language=zh&platformType=1`（缺 `currency` → `err_code 41000`「币种已关闭」）。
- 响应是密文 `{"encryptString":"..."}`（`customer/uploadFile` 与部分租户的 `uploadpay` 直接回明文 JSON），只为**解密响应**才需要 AES 协议：
  - `key = md5(STATIC_TOKEN + md5(STATIC_TOKEN))[2:18]`（md5 十六进制串取第 2–17 位，16 字符）
  - `IV = 5421698523412578`，模式 AES-128-CBC，响应填充 **PKCS7**（请求 ZeroPadding / 响应 PKCS7，别混）
- 上传白名单按租户不同：2636 放 png/jpg/mp4；2288 仅图片/视频，html/svg/php/双扩展名一律 416。
- 执行机有系统代理时必须 `--noproxy '*'`。

## 1. 匿名写公开前缀：财务充值凭证 `uploadpay`（pay/）

```
POST /hall/api/finance/certify/uploadpay?currency=USDT&language=zh&platformType=1 HTTP/1.1
Host: <api_domain 或 数字子域>
siteCode: <siteCode>
Content-Type: multipart/form-data; boundary=X
(不携带 token / Token / sign / Cookie)

--X
Content-Disposition: form-data; name="uploadfile"; filename="zz.jpg"
Content-Type: image/jpeg

<JPEG 字节>
--X--
```

响应 200，body `{"encryptString":"..."}`；解密后：

```json
{"code":1,"msg":"返回成功","data":{
  "serverDir":"pay/70d20970ec674d52803e1794415165169190871.jpg",
  "successLinks":["https://<bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com/pay/70d20970ec...871.jpg"]}}
```

回读验证（匿名，无签名）：

```
GET https://<bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com/pay/<hash>.jpg HTTP/1.1
Host: <bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com
--> 200  Content-Type: image/jpeg  Content-Length: 1046  <就是所传字节>
```

判据：`successLinks` 里的 URL **不需要任何签名**即 200，说明 `pay/` 前缀是公开读桶目录 —— 匿名可当图床往真实充值凭证目录塞任意图片，运营审核侧会看到验证者可控文件。

## 2. 匿名写站级私有 KYC 目录：`backstage/upload` + `Upload-Business-Id: KYC_HIP`

```
POST /hall/api/backstage/upload?currency=USDT&language=zh&platformType=1 HTTP/1.1
Host: <api_domain>
siteCode: <siteCode>
Upload-Business-Id: KYC_HIP
Image-Validation-Mode: loose
Content-Type: multipart/form-data; boundary=X
(不携带 token / Token / sign)

--X
Content-Disposition: form-data; name="uploadfile"; filename="zz.jpg"
Content-Type: image/jpeg

<JPEG 字节>
--X--
```

响应 200：

```json
{"code":1,"msg":"返回成功","data":{"url":
"{$WG_BUCKET_SITE$}/siteadmin/private/kyc/hip/30b4a412aeb5ce9cb453eabdedda7206.jpg?x-oss-credential=<REDACTED_AK>%2F20261111%2Fap-southeast-1%2Foss%2Faliyun_v4_request&x-oss-signature=<REDACTED_SIG>"}}
```

- 占位符 `{$WG_BUCKET_SITE$}` 换成 `<bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com`，带 query 签名 GET → `200`（57 字节，即所传内容）。
- 去掉 query 签名 GET → `403 <Code>AccessDenied</Code>` ⇒ 对象确实落在**站级私有** KYC 目录，读权限来自服务端用**长期 RAM AK** 现场签的 URL（`x-oss-credential` 里的 AK ID 是运维常驻凭据，不是临时 STS）。
- 影响面：匿名者可把任意内容写进证件审核目录（污染 KYC 工单/伪造材料投递位），并无限次调用该接口换取任意私有对象的签名读取链接。URL 里的 AK ID 也把后端对象存储账号暴露到前端可见响应里。

## 3. 匿名写公开反馈目录：`backstage/customer/uploadFile`（feedback/upload/）

```
POST /hall/api/backstage/customer/uploadFile?currency=USDT&language=zh&platformType=1 HTTP/1.1
Host: <api_domain>
siteCode: <siteCode>
Content-Type: multipart/form-data; boundary=X

--X
Content-Disposition: form-data; name="uploadfile"; filename="zz.png"
Content-Type: image/png

<PNG 字节>
--X--
```

→ `{"code":1,"msg":"返回成功","data":{"fileLink":"https://<bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com/feedback/upload/897658697_20261112070133.594.jpg"}}`
匿名 GET → `200 image/jpeg`，`Content-Disposition: attachment`，`Cache-Control: max-age=86400`，body 首字节 `89504e470d0a1a0a`（= 上传的 PNG 字节）。文件名前缀 `<uid>_` 就是服务端认定的游客 useridx，后缀与时间戳由服务端生成。

## 4. 阴性/阳性对照（必做）

| 请求 | 响应 | 结论 |
|---|---|---|
| 三个接口 **不带 token** | 200 / code=1，正常落盘 | 匿名分支被接受 |
| 带页面 `staticToken` | 与不带 token **完全一致** | staticToken 不是凭据，只是游客标识 |
| 带随机 UUID `token` | `{"code":-1,"err_code":410099,"msg":"当前设备已被登出，请重新登录"}` | 网关做了设备态校验，**不是**「任何 token 都放行」 |
| 上传 pdf/txt/zip | `4112416` | 扩展名白名单 |
| HTML 内容伪装 `.jpg` / `.svg` / `.php` / `.jpg.html`（即使正文为合法 PNG 魔数） | `416`「您上传的文件格式或者文件大小不符合」 / 部分租户 `403 forbidden` | 有内容嗅探，不能直接托管 HTML/SVG/PHP |
| 0 字节 / 6MB | `416` | 大小校验 |
| `Upload-Business-Id: siteadmin` / 未知值 / 带 `../` | `{"code":402,"msg":"操作失败"}` | 业务 id 是固定枚举（claim、KYC_HIP 有效） |

410099 这条对照是定性的关键：它证明前面成功不是伪造凭据，而是网关把「无 token」回落成了共享游客身份。

## 5. 判据速记

1. 匿名 POST 上传接口 → 200 且解密后 `code=1`、返回 OSS URL/路径。
2. `uploadpay` / `uploadFile` 返回的 URL **不带签名** GET 得 200 + 原字节 ⇒ 公开可写可读。
3. `backstage/upload(KYC_HIP)` 返回 URL 带 `x-oss-signature`，去掉签名 403 ⇒ 私有目录 + 服务端长期 AK 签名。
4. 随机 token 对照必须 410099，否则先怀疑自己是不是拿了有效游客会话。

## 6. 失败时的常见原因

- **不解密就判失败**：`uploadpay` 等返回 `{"encryptString":...}`，要按 §0 的 key/IV/PKCS7 解出 `code`。
- **带了 token**：任何非空且无效的 token 都会触发 410099；想走匿名分支就把认证头全去掉。
- **`siteCode` 错/缺**：会落到别租户或返回业务错误码；从 `/cocos/config_data.json` 取，别猜。
- **缺 `currency` 参数**：`err_code 41000`「币种已关闭」，会误判成接口不可用。
- **拿静态托管的站点主域直接打 /hall**：405 + OSS XML `<Code>MethodNotAllowed</Code>`，要换 api_domain。
- **文件名后缀不在白名单**：pdf/txt/zip → 4112416；html/svg/php/双扩展 → 416；想放 HTML 会被内容嗅探拦，别在这条链上期待存储型 XSS。
- **想改目录/改名**：文件名 `../../` 与 `%2e%2e%2f` 被消毒，key 恒为 `<uid>_<ts>.<ext>`；自定义 `Upload-Dir` / `Upload-Path` 头或 `dir` / `path` 表单字段 → 419。
- **KYC 那条桶域名没替换**：响应里是 `{$WG_BUCKET_SITE$}` 占位符，必须换成真实桶域名再 GET。
- **影响边界写法**：`pay/` 与 `feedback/upload/` 是公开读，可如实写「匿名写入并公开回读」；`siteadmin/private/kyc/hip/` 是私有读，只能写「匿名写入私有目录 + 回吐长期 AK 签名 URL」，不要写成「KYC 目录被公开下载」；匿名 DELETE 对象 → 403（bucket ACL），不能写成「可删改」。

## 7. 第二租户复验：siteCode=2288（前端 8cc131.com → 网关 8cc003.com，task#36 / finding 165）

同一套两个公开前缀入口在 2288 租户成立，桶 `isepl9-2288-ppp.oss-accelerate.aliyuncs.com`，匿名游客 id `897658697`：

```bash
# 客服反馈图（公开 feedback/upload/）
curl -sk --noproxy '*' -X POST \
  'https://8cc003.com/hall/api/backstage/customer/uploadFile?currency=USDT&language=zh&platformType=1' \
  -H 'siteCode: 2288' \
  -F 'uploadfile=@probe.png;type=image/jpeg'
# → {"code":1,"msg":"返回成功","data":{"fileLink":"https://isepl9-2288-ppp.oss-accelerate.aliyuncs.com/feedback/upload/897658697_20261112070133.594.jpg"}}

# 充值凭证（公开 pay/，响应为密文体，AES 解密后取 successLinks）
curl -sk --noproxy '*' -X POST \
  'https://8cc003.com/hall/api/finance/certify/uploadpay?currency=USDT&language=zh&platformType=1' \
  -H 'siteCode: 2288' \
  -F 'uploadfile=@probe.png;type=image/jpeg'
# → 解密 {"code":1,"data":{"serverDir":"pay/<hash>.png","successLinks":["https://isepl9-2288-ppp.oss-accelerate.aliyuncs.com/pay/<hash>.png"]}}
```

- 落地对象响应头：`HTTP/1.1 200 OK` / `Content-Type: image/*` / `Content-Disposition: attachment` / `Cache-Control: max-age=86400` / `Server: AliyunOSS`，body 首字节 `89504e470d0a1a0a` 与上传字节一致。
- 2288 比 2636 更窄：`.html` / `.svg` / `.php` / `.jpg.html`（正文为合法 PNG 魔数）一律 `code=416`；0 字节与 6MB → 416；`Upload-Business-Id` 未知/siteadmin/穿越 → `402`「操作失败」。
- 结论：本条（id=1333）已把 `customer/uploadFile` + `uploadpay` 两个入口与公开 `pay/`、`feedback/upload/` 的判定写全，2288 只是第二租户复验，不构成新入口，无需另立条目。