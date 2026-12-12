# 站点自有 OSS 桶「写面 / 控制面」全链证否矩阵

## 0. 本条定位

- 读腿（品牌域同源读回、私有目录 403、主动内容 416）见 kb#29492
- 键名不可控（filename 穿越 / 后缀伪装）见 kb#29046；x-object-id 头不可控见 kb#29146

**本条只回答一个问题**：已经拿到「零凭据业务接口上传」之后，能不能升级为
任意键写入 / 覆盖站点静态件 / 桶列表枚举 / 反代写删 / 改渲染类型 / 托管主动内容 / 读私有对象？

**答案：不能。** 下面这张矩阵 30 发以内跑完即可收口，同类站群不必反复重测。

## 1. 前置条件

- 一条已成立的零凭据写入链（拿到至少一个对象 key 用于回读对照）
- 写入侧头族：`siteCode:<n>` / `currency: CNY` / `language: zh-CN` / `platformType: 5` /
  `domain: <主站域>` / `x-data-mode: plain` + `Image-Validation-Mode: loose`
- multipart 字段名必须**精确**为 `uploadfile`；正文必须是真实可解析的 PNG（服务端会重编码）
- `curl -sk --noproxy '*'` 直连（该族对平台代理常 TLS 失败）；串行 ≥1.5s

## 2. ① 匿名 PutObject（决定性阴性，3 发）

```bash
B='https://<bucket>.oss-accelerate.aliyuncs.com'
S3='https://<bucket>.s3.ap-east-1.amazonaws.com'
curl -sk --noproxy '*' -X PUT "$B/artex-probe-$RANDOM.txt" \
  -H 'Content-Type: text/plain' --data 'ARTEX-QA-PROBE' -D -
```
判据（三条入口各一发：accelerate 域名、`/feedback/upload/` 前缀、S3 镜像桶）：
```
HTTP/1.1 403 Forbidden
<Error><Code>AccessDenied</Code>
<Message>You have no right to access this object because of bucket acl.</Message></Error>
```
PUT 后再 GET 该键 → 站点 404 页。
⇒ **匿名方不能任意 PutObject、不能覆盖桶内既有静态件（如 /cocos/config_data.json）。**

## 3. ② 桶元信息与匿名列举（只读，5 发）

```bash
curl -sk --noproxy '*' -D - "$B/?acl"
curl -sk --noproxy '*' -D - "$B/?policy"
curl -sk --noproxy '*' -D - "$B/?location"
curl -sk --noproxy '*' -D - "$B/?versioning"
curl -sk --noproxy '*' -D - "$B/?list-type=2&prefix=claim/upload/&max-keys=5"
```
判据：
- `?acl/?policy/?location/?versioning/?bucketInfo` → **403** + `<Message>The bucket you access does not belong to you.</Message>`
- 列举请求 → **200 但正文是 text/html 的 SPA 壳**（本例 154287B），**没有 `<ListBucketResult>`**
- S3 镜像 `?prefix=` → 403 AccessDenied

⚠️ **最容易踩的假阳性**：看到 200 就判「可列举」。必须校验正文是否 XML 且含 `ListBucketResult/KeyCount`；
HTML/SPA 兜底页 = 不可列举。

## 4. ③ 品牌域反代的方法面（只读白名单，3 发）

```bash
H='https://<brand-host>'
curl -sk --noproxy '*' "$H/feedback/upload/<key>.png" -o r.bin -D -; md5sum r.bin
curl -sk --noproxy '*' -X PUT    "$H/feedback/upload/artex-$RANDOM.txt" --data 'x' -D -
curl -sk --noproxy '*' -X DELETE "$H/feedback/upload/artex-$RANDOM.txt" -D -
```
判据：
- GET → 200 + `content-type: image/png` + `etag`（去引号小写）== `md5(正文)`，且带 `x-oss-*` 头
  ⇒ 证明是按 key 直穿桶对象，不是 SPA 兜底
- PUT / DELETE → **404 / 13B `404 Not Found`**
- `GET /feedback/upload/`、`/claim/upload/` 等前缀目录 → 200 但返回 155KB 级 SPA catch-all（不是目录索引）

⇒ 反代只镜像「公有读」这一层权限：无写、无删、无前缀列举。

## 5. ④ 响应头覆盖（想改写渲染类型，4 发）

```bash
for q in 'response-content-type=text/html' \
         'response-content-type=text/html%3Bcharset%3Dutf-8' \
         'response-content-disposition=attachment%3Bfilename%3Dx.html' \
         'response-content-type=text/html&response-content-disposition=inline'; do
  curl -sk --noproxy '*' -D - -o /dev/null "$H/feedback/upload/<key>.png?$q"
done
```
判据：全部 **400 / 372B application/xml**（OSS 要求对响应头覆盖签名）。
对照组：`?x-oss-process=image/info` → 200/173B application/json（只出图像元信息）

⇒ 无法把 `image/png` 对象改成 `text/html` 渲染，同源脚本执行不成立。

## 6. ⑤ 键名与目录控制（12 发，全服务端决定）

`Upload-Business-Id` 8 种穿越形态（逐条实测）：

```
claim/../..      ../../artexprobe   ../artexprobe        claim/../../artexprobe
..%2f..          claim%2f..%2f..    claim/..             /artexprobe
```
→ 全部 **200 / 90B** `{"errorCode":4112402,"code":402,"msg":"操作失败，请联系客服"}`

其余控制面（全部被忽略，回吐键不变）：

| 注入点 | 结果 |
|---|---|
| multipart 额外字段 `objectKey` / `path` | 200 受理，键仍 `claim/upload/<uid>_<ts>.png` |
| 查询参数 `?path=` | 同上 |
| 请求头 `x-object-key` / `x-oss-meta-content-type` | 同上 |
| `customer/uploadFile` 同类字段/查询 | 键仍 `feedback/upload/<uid>_<ts>.png` |

⇒ 目录与文件名 **100% 服务端生成**，写不出 `claim/upload/../feedback/upload/`，无法覆盖他人对象或站点静态件。

## 7. ⑥ 主动内容（svg / html / js，4 发）

- `filename=a.svg` + PNG 正文 → 200 / 111B `{"errorCode":4112416,"code":416,"msg":"您上传的文件格式或者文件大小不符合"}`
- `filename=a.png` + 合法 PNG 正文，但声明 `Content-Type: image/svg+xml` → 200 受理；
  落盘后经品牌域回读 **200 / content-type: image/png**，md5 == ETag

⇒ 服务端按**真实图片内容重编码**并忽略客户端声明 MIME；目标域名下不存在 svg/html/js 落点。

## 8. ⑦ 并列上传 handler 的零凭据面（3 发）

| 入口 | 结果 |
|---|---|
| `/hall/api/club/manager/uploadFile` | 200 / 98B `{"errorCode":41150,"msg":"现金模式站点不支持俱乐部功能"}` |
| `/hall/api/finance/certify/withdrawAccountUpload` | 200 / 98B `{"errorCode":41050,"msg":"试玩账号无权限，请联系客服！"}` |
| `/hall/api/finance/certify/uploadpay` | 200 / 512B chipher 密文；用 staticToken 派生密钥解包报 padding 错（**独立会话密钥**），pdf/svg/html 一律 41050 |

⇒ 三条并列链均无零凭据落盘，不能扩展写入面。

## 9. 结论与定级

| 升级方向 | 结论 |
|---|---|
| 任意键 PutObject / 覆盖静态件 | 否（403 bucket acl，双桶双入口） |
| 桶匿名列举 | 否（SPA 壳 / 403） |
| 反代 PUT / DELETE | 否（404） |
| 改渲染类型（头覆盖） | 否（400 要签名） |
| 键名 / 目录控制 | 否（服务端固定 `前缀/<uid>_<ts>.png`） |
| svg/html/js 托管 | 否（416 或按真实图片重编码） |
| 私有 KYC 目录读取 | 否（403，见 kb#29492） |
| 并列 handler 扩展写面 | 否（业务门 / 独立密钥） |

**剩余真实能力**：未认证方把栅格图写入生产桶并经品牌可信域名引用 + 24h 边缘缓存
⇒ 「品牌域图片托管」社工面（伪造客服/收款二维码截图、活动物料）+ 存储与品牌信任滥用。
**定级 medium，不可上调**；不构成执行权限、数据读取或资金链路影响。

修复建议：给 backstage 上传接口加身份校验 + 目录级 ACL + 上传频控；
给桶对象补 `X-Content-Type-Options: nosniff` 与 `Content-Disposition: attachment`。

## 10. 失败 / 误判速查

| 现象 | 原因 |
|---|---|
| 列举 200 就判「桶可列」 | 正文是 HTML/SPA 兜底页，务必查 `ListBucketResult` |
| 上传 416 判「接口不可用」 | 这是格式校验在起作用，是**阴性证据**，不是复现失败 |
| 拿 .svg 得到 200 判「可托管主动内容」 | 必须回读看 content-type 与 md5，服务端会重编码为 image/png |
| 品牌域 GET 200 但正文是 15 万字节 HTML | 打到了 SPA catch-all（前缀目录或错误 key），看有没有 `x-oss-*` 头 |
| 全部 TLS 000 / 超时 | 走了平台代理，改 `--noproxy '*'` 直连 |
| PutObject 返回 200 | 该桶真的开放匿名写 ⇒ 立刻停手，只写一个可回滚探针键并记录，别批量灌写 |