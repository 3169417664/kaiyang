# 悬空 S3 桶引用判定 → 桶名抢占（以 AEGET 2FA 下载页为例）

## 0. 结论一句话
被审计页面把下载按钮硬编码到一个**已不存在**的 S3 桶；S3 命名空间全局唯一且先到先得，因此该桶名可被任意 AWS 账号注册，从而接管这条分发链。

## 1. 前置条件
- 目标页面公网可读，无需任何凭据即可完成判定（本案如此）。
- 抢占/投递危害需要：一个能创建 S3 桶的 AWS 账号 + 与页面引用完全一致的**区域**（本案 ap-southeast-1）+ 完全一致的**对象路径**。
- 不需要目标站任何账号，也不需要目标侧任何权限。

## 2. 被测点（真实回显）
请求：
```
GET /googleAuth/download.html HTTP/1.1
Host: www.aeget.com
User-Agent: <ARTEX_UA>
```
响应：
```
HTTP/1.1 200 OK
Content-Type: text/html
Content-Length: 3396
```
正文关键片段（原样）：
```html
<title>下载谷歌验证器</title>
...
<a href='https://koi-1.s3.ap-southeast-1.amazonaws.com/android/ggyzq_907293.apk' class="bg000">Android 本地下载</a>
```
即：登录二因素引导页 → 「Android 本地下载」 → `koi-1` 桶。

## 3. 判空：三端点 + 对象级
```bash
# 对象级（页面实际引用的完整 URL）
curl -sSI "https://koi-1.s3.ap-southeast-1.amazonaws.com/android/ggyzq_907293.apk"
# 桶级：区域端点 / us-east-1 端点 / 全局端点
curl -sSI "https://koi-1.s3.ap-southeast-1.amazonaws.com/"
curl -sSI "https://koi-1.s3.us-east-1.amazonaws.com/"
curl -sSI "https://koi-1.s3.amazonaws.com/"
```
四者回显一致：
```
HTTP/1.1 404 Not Found
Content-Type: application/xml
Content-Length: 315
```
```xml
<Error><Code>NoSuchBucket</Code>
<Message>The specified bucket does not exist</Message>
<BucketName>koi-1</BucketName>
</Error>
```

## 4. 写侧对照（排除"桶存在但禁写"）
```bash
curl -sS -X PUT \
  -H "Content-Type: text/plain" \
  --data-binary "HARBOR_MARKER_c3e66e4b9991_$(date +%s)" \
  "https://koi-1.s3.ap-southeast-1.amazonaws.com/harbor_probe_c3e66e4b9991.txt"
```
回显：`HTTP/1.1 404 Not Found` + `<Code>NoSuchBucket</Code>`。
> 关键区分：**403 AccessDenied = 桶存在但无权写**（不可抢占）；**404 NoSuchBucket = 桶名没人占**（可抢占）。

## 5. 机制对照（重要，防误判）
同一个出口下对另一个确实存在的桶做同样请求：
```bash
curl -sSI "https://xexfiles.s3.ap-southeast-1.amazonaws.com/"
# HTTP/1.1 301 Moved Permanently
# x-amz-bucket-region: ap-northeast-1
```
说明：**301 + X-Amz-Bucket-Region 表示"桶存在，只是不在你请求的区域"**。因此「全端点 404 NoSuchBucket」不是错区域造成的假象，也不是权限问题。

## 6. 判据表
| 现象 | 含义 | 可利用性 |
|---|---|---|
| 三端点均 404 `NoSuchBucket`，PUT 亦 404 | 桶名在 S3 全局未注册 | 可抢占（本案） |
| 301 + `X-Amz-Bucket-Region: <region>` | 桶存在于别的区域 | 换该区域端点复测；不可抢占 |
| 403 `AccessDenied`（GET/PUT） | 桶存在且拒绝匿名 | 不可抢占，可另试 `?list-type=2` 列举 |
| 200 + `ListBucketResult` | 桶存在且可匿名列举 | 直接 info-leak，按对象清单继续 |
| 200 + 正常对象 | 桶活着且公开 | 看是否能覆盖同名对象（一般需凭据） |

## 7. 抢占与验证路径（危害推演，本轮未执行）
1. 用自控 AWS 账号在 `ap-southeast-1` 创建桶 `koi-1`（桶名一旦被他人注册就永久失去，先确认无人占）。
2. 按原路径写入对象：`/android/ggyzq_907293.apk`（以及页面里所有被引用的路径）。
3. 访问官方页 `https://www.aeget.com/googleAuth/download.html`，点「Android 本地下载」，确认下载到的是自己的 marker 文件。
4. 收尾：删除对象 → 删除桶（避免长期占用与法律风险）；marker 用无害文本而非可执行载荷。
5. 若不打算实际抢注，仅申报：说明该按钮当前对真实用户直接 404（功能已坏），同时存在接管风险。

## 8. 常见误判 / 失败原因
- **只测了页面引用的那一个区域端点**：桶可能在别的区域（301 才说明存在），必须三点交叉。
- **把 403 当成 404 一类**：403 说明桶有人占，结论完全不同。
- **拿 `koi-1.s3.amazonaws.com` 的 200 当桶存在**：全局端点对不存在的桶同样返回 `NoSuchBucket`（部分 SDK 会包装成不同 XML，看 `<Code>`）。
- **没做写侧对照**：只凭 GET 403 就断定"未授权可写/不可写"都会错，PUT 的 Code 才是判据。
- **SPA / CDN 回落**：若前端是静态站点，任意路径都可能 200 返回首页 HTML（无 `ListBucketResult`、无 `NoSuchBucket`），此时不能用状态码判定桶状态，只能看响应体 XML。
- **桶名格式**：S3 桶名全局唯一、3–63 位小写；若页面里的名字本身非法（含下划线/大写），则不可能被任何人注册，属于纯死链而非可抢占。
- 目标侧改版会随时修掉；复测先重取页面确认链接仍存在。

## 9. 影响面
- 该桶位于**登录二因素（谷歌验证器）分发链**，用户按官方引导下载 → 抢占者可投递任意 APK（伪造验证器），等价于在 2FA 环节做供应链投毒。
- 当前实际影响：按钮对用户直接 404，2FA 引导功能已失效（可用性问题），叠加桶名接管风险（安全问题）。
