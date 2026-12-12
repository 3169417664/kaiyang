# 白标博彩 SaaS 后台 /hall/api/backstage/upload → Upload-Business-Id: claim 匿名写公开桶前缀

> 同一端点已有姊妹条目：`hall-multipart-upload-anon-pay-public-kyc-private-oss-write`（id=1333，KYC_HIP 分支 → 私有目录 + 长期 AK 签名 URL）、`网关-无-token-回落-guest-...`（id=1334，游客回落机理）。
> 本条的增量：**claim 分支落公开可读前缀**；同栈不同租户扩展名白名单差异极大（1366 连私钥/证书/压缩包/APK 都过，2288 只收图片/视频）—— 别拿别的租户结论直接套。

## 0. 前置条件

- 目标为白标博彩 SaaS 栈（Cocos Creator + Vue3/Vite 前端，`/hall` 统一网关，多租户靠请求头 `siteCode` 选站），站点主域由 S3/OSS 静态托管（对其 POST /hall/* 返回 405 MethodNotAllowed），真实网关在 `config_data.json` 的 `api_domain` 列表里。
- **不需要任何账号**：`token` 头留空即可；带前端公开静态 token 结果一致；带随机 token 反而 410099。
- 需要 `siteCode`：从 `<host>/cocos/config_data.json` 解出（AES-128-ECB，key=`thanks,pig4cloud`），或从任意静态资源 URL 的 `<bucket>-<siteCode>-ppp` 段读出。
- 公共查询参数必须齐：`currency=USDT&language=zh&platformType=1`（缺 `currency` → `err_code 41000`「币种已关闭」）。
- 上传接口走 multipart，**body 不加密**，不需要 `x-data-mode: json_cipher` 的响应解密（该接口直接返回明文 JSON；其他 /hall 接口才返回 `{"encryptString":...}`）。
- 执行机有系统代理时必须 `--noproxy '*'`，否则请求被本地代理接管。

## 1. 匿名上传（定性）

```
POST /hall/api/backstage/upload?currency=USDT&language=zh&platformType=1 HTTP/2
Host: <api_domain>
token:
siteCode: <siteCode>
Upload-Business-Id: claim
Image-Validation-Mode: loose
Origin: https://<lobby-host>
Content-Type: multipart/form-data; boundary=----X

------X
Content-Disposition: form-data; name="uploadfile"; filename="zzprobe.png"
Content-Type: image/png

<真实 PNG 字节>
------X--
```

响应：

```json
{"code":1,"msg":"返回成功","time":1794416831,"data":{
  "url":"https://<bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com/claim/upload/<userIdx>_<yyyymmddHHMMSS.mmm>.png"}}
```

- `<userIdx>` 是服务端为匿名请求分配的共享游客 id（1366 实测 `357707409`，2288 实测 `897658697`）。文件名由服务端生成，格式 `<userIdx>_<时间戳>.<ext>`。
- `claim` 前缀对应"理赔/申诉凭证"业务，落的是站点 `config_data.json` 里 `web_bucket_url` 指向的同一个桶。

## 2. 回读（必做，区分"网关假成功"与"真落盘"）

```
GET https://<bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com/claim/upload/<userIdx>_<ts>.png HTTP/1.1
Host: <bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com
```

判据：`HTTP/1.1 200 OK` + `Content-Type: image/png` + `Content-Length` 等于服务端生成对象大小（真正字节），且**不带任何签名/Cookie**。⇒ 该前缀是公开读目录，桶 ACL 对 `claim/upload/` 匿名可读。

## 3. 扩展名白名单（按租户实测，差异极大）

siteCode=1366（宽）：

| 扩展名 | 结果 |
|---|---|
| `.png` `.jpg` | code=1，落 `claim/upload/`（OSS） |
| `.pem` `/` `.crt` `/` `.key` | code=1；`.pem` 实测被规范化成 `.crt` 落盘 |
| `.p12` `.jks` `.zip` `.doc` `.mp4` `.woff` | code=1，同前缀 |
| `.apk` | code=1，但落到另一套桶：`https://<bucket>-<siteCode>-ppp.s3.ap-east-1.amazonaws.com/claim/upload/<userIdx>_<ts>.apk` |
| 文本内容伪装 `image/png` | 1366 loose 下放行；部分租户会 416/417/419 |

siteCode=2288（窄，只收图片/视频）：

| 输入 | 结果 |
|---|---|
| `.png` `.jpg` `.jpeg` `.gif` `.webp` `.mp4` | code=1，落 `claim/upload/` |
| `.svg` `.pdf` `.txt` `.zip` `.pem` `.apk` | `416 / 4112416`「上传失败」 |
| HTML 内容伪装 `.png` | `403 forbidden`（内容嗅探在此租户生效） |
| 文件名 `../../siteadmin/certificate/x.png` | 被消毒为 `claim/upload/897658697_<ts>.png` |

影响面：可匿名把文件托管到平台自有品牌域下（可信域分发），也可污染 `claim/` 真实业务凭证目录 —— 运营审核侧看到的是验证者可控文件。

## 4. 边界（不要过度声称）

- **业务 id 白名单真实生效**：`Upload-Business-Id` ≠ `claim` / `publicityPlaza` 时（实测 60+ 猜测：`certificate`、`siteCertificate`、`siteadmin`、`domain` 等）统一返回 `{"errorCode":4112402,"code":402,"msg":"操作失败，请联系客服"}`。⇒ 不是"任意前缀都能写"。
- **不能控路径**：文件名 `../../siteadmin/certificate/x.key`、`siteadmin/certificate/x.key` 都被消毒回 `claim/upload/<userIdx>_<ts>.<ext>`；自定义 `Upload-Dir` / `Upload-Path` 头或 `dir` / `path` 表单字段 → `419`「上传失败，请更换图片后重试」。
- **不能自清理**：匿名 `DELETE <对象URL>` → `403`（bucket ACL），写进去的对象只能由运营侧删。
- `Image-Validation-Mode`（`loose` / `strict` / 缺省）只影响错误码（416 内容不合法 / 417 / 419），不影响认证判断，也不会把非图片内容变成"合规图片"。
- 同一网关下其他上传路由：`GET /hall/api/backstage/upload` → 404（只接受 POST）；POST 不带文件 → `code=414 上传失败`。

## 5. 判据速记

1. 匿名（token 头留空）POST multipart → 200 且 `code=1` 且 `data.url` 指向 `<bucket>-<siteCode>-ppp.*`。
2. 对该 URL 无签名 GET → 200 + 原始字节 ⇒ 公开可写可读。
3. 随机 token 对照 → `410099`（"当前设备已被登出"）⇒ 成功来自游客回落，不是无校验、也不是凭据伪造。
4. 非白名单业务 id 对照 → `402 / 4112402` ⇒ 白名单生效，收敛结论。

## 6. 失败时的常见原因

- **带了随机 token**：立即 410099；要打匿名分支就把认证头全部去掉。
- **没带 siteCode 或填错**：落到别的租户或直接业务报错；siteCode 必须从目标站自己的 `config_data.json` / 静态资源 URL 取，别抄别人的。
- **缺 `currency` 参数**：`err_code 41000`「币种已关闭」，会误判成接口不可用。
- **拿静态站主域直接打 /hall**：405 + OSS XML（`<Code>MethodNotAllowed</Code>`），要换 `api_domain`。
- **想用非白名单业务 id 落自定义前缀**：402。白名单每个租户不同，先探 `claim`、`publicityPlaza`。
- **期望响应是密文**：本接口返回明文 JSON；别套其他 /hall 接口的 AES-CBC 解密流程，会把正常响应当失败。
- **期望改名/改目录绕过**：文件名与目录参数都被服务端重写，这条路走不通（见 §4）。

## 7. 租户定位流程（新目标照抄）

```bash
# 1) 取租户配置（目标站是静态 OSS 也能取）
curl -s https://<lobby-host>/cocos/config_data.json
# base64 → AES-128-ECB(key=thanks,pig4cloud) 解密，得到：
#   {"siteCode":"2288",
#    "web_bucket_url":["https://<bucket>-2288-ppp.oss-accelerate.aliyuncs.com/cocos/config_data.json", ...],
#    "api_domain":["https://8cc003.com","https://8cc002.com","https://8cc001.com", ...]}

# 2) 逐个 api_domain 试网关存活（静态主域会 405）
for h in 8cc001.com 8cc002.com 8cc003.com; do
  echo "== $h"; curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' \
    -X POST "https://$h/hall/api/backstage/upload?currency=USDT&language=zh&platformType=1" \
    -H 'siteCode: 2288' -H 'Upload-Business-Id: claim'
done

# 3) 命中后按 §1 上传、§2 回读、§3 判据 收敛
```

## 8. 本次（task#36 / finding 138）实测记录

- 目标：`8cc131.com`（前端静态 OSS，`web-al-oss-2g8f2t52x8.scf777.net`），租户 `siteCode=2288`。
- 网关：`api_domain` 列表中的 `https://8cc001.com`（8cc131 自身 /hall → HTTP/2 405 `MethodNotAllowed`）。
- 匿名身份：`897658697`；桶：`isepl9-2288-ppp.oss-accelerate.aliyuncs.com`。
- 成功对象：`claim/upload/897658697_20261112023004.859.png`（113B，回读 200 + image/png + `X-Oss-<REDACTED>-Download: true`），同批 `…022916.976.jpg`、`…022932.516.webp`。
- 对照：随机 UUID token → `{"code":-1,"err_code":410099}`；`Upload-Business-Id: certificate` → `{"errorCode":4112402,"code":402}`。