# OnePlace marketplace-api 头像上传面：阴性收口 + nginx 体积阈值指纹

## 结论（一句话）
`POST /app/api/v1/profile/photo` 的类型门是真的，**但存储落地这一步恒定失败**，与图片内容/文件名/扩展名/Content-Type 真实性无关 —— 该写面在「任意内容托管 / 路径穿越 / 跨租户上传物读取」三个方向上都不可用。

## 端点契约
- URL：`https://marketplace-api.oneplace-platform.com/app/api/v1/profile/photo`
- 方法：仅 POST（GET → 405 / 199B `{"data":"Method GET not supported"}`）
- 前置：`X-API-Key: <KEY>` + `Authorization: Bearer <AT>`（双前置，非匿名）
- multipart 单字段：**只认 `file`**；`photo=` / `image=` 走另一分支，回 422/**232B**（"well-formed but unable to be followed due to semantic errors"）
- 文档宣称 ≤5MB / JPG+PNG

## 判据表（2026-11-12 实测，25 发）
| 变体 | 结果 |
|---|---|
| 1×1 JPEG 634B | 422 / 181B |
| 1×1 PNG 69B | 422 / 181B |
| 200×200 EXIF+GPS JPEG 1488B | 422 / 181B |
| filename=`../../probe.jpg` | 422 / 181B |
| filename=`probe.jpg.php` | 422 / 181B |
| filename=`.jpeg` / `.JPG` | 422 / 181B |
| JPEG 字节 + `type=image/png` | 422 / 181B（**不** 415） |
| PNG 字节 + `type=image/jpeg` | 422 / 181B（**不** 415） |
| `type=image/jpg` | 422 / 181B |
| 同一请求两个 `file` 部件 | 422 / 181B |
| 源站直连 `--resolve :443:49.12.147.190` | 422 / 181B（与 CF 边缘逐字节同态） |
| 零字节 file | **400 / 163B** "Profile photo file is required" |
| `photo=` / `image=` 字段名 | **422 / 232B**（不同分支，证明 DTO 只绑 file） |
| JSON body `{"photoUrl":...}` | **415 / 229B** |
| 非图片字节伪 image/png | 422（此前 fact 52532 实测） |
| `type=text/html`（字节仍是 PNG） | **415 / 191B** "Only JPEG and PNG images are allowed" |

关键点：**交叉错配不产生 415** ⇒ 类型门只看客户端声明的 Content-Type；而落地失败与真实字节无关。

## 证伪「这是统一拦截层伪造」的独立证据（耗时）
同一端点、同一账号、交替各 2 发：
- `file=` + 合法 JPEG → TTFB **0.4570s / 0.4624s**，LEN=181
- 同文件改 `photo=` → TTFB **0.2139s / 0.1857s**，LEN=232

4 发无交叉、稳定差 ~250ms ⇒ 服务端在 `file` 分支上真做了额外工作（解析/尝试存储）之后才失败。**这是把「恒 422」判成「后端存储未接线」而不是「被墙/假回显」的核心依据。**

## nginx client_max_body_size 指纹（可复用到同实例其它上传面）
- 734,626B JPEG → 422/181B（应用层可达）
- 1,527,300B / 1,527,499B / 3,807,666B → **HTTP=413 / 578B**，body 为 nginx 原生页：
  `<h1>413 Request Entity Too Large</h1><hr><center>nginx</center>`，响应头 `server: cloudflare`（CF 原样透传回源 413），TTFB 0.15–0.18s（边缘即拒）
- ⇒ 实际阈值在 **~0.73MB 与 ~1.5MB 之间**，远低于文档宣称的 5MB；Spring 侧的 5MB 校验分支**结构性不可达**。
- **复用建议**：该实例任何大 body / 分块 / 上传测试以 **734KB 为安全上界**，别撞 413 浪费包；同时 413 的 TTFB（<0.2s）与 422 的 TTFB（>0.4s）可用来快速判定请求是停在边缘还是进了应用。

## 上下游旁证（为什么判「存储未接线」）
1. `libapp.so` 字符串表存在 `storageBucket` 常量 —— 客户端预期有对象存储。
2. `GET /v1/profile` 响应体只有 accountId/customUserId/firstName/lastName/email/country/preferredLanguage/isActive/createdAt/updatedAt，**无 photo/photoUrl/avatar 任何字段**；`UpdateProfileRequest` schema 同样没有。⇒ 上传成功也不会回显 URL，无法据此判定存储位置与匿名可达性。
3. 同实例 `create-order` 全通道 503（fact 51798）形态相同 ⇒ 疑似同一批「生产配置里应有但未填的密钥位」。

## 本轴已证否（勿重复派活）
- 任意文件写入 / 路径穿越：未成立（`../../` 与全部变体同形 422，无落地路径可观测）
- 任意内容托管 / 存储型 XSS / 免鉴权托管：未成立（415 拦类型、422 拦落地）
- 跨租户读取他人上传物：**结构性无法验证** —— 无上传成功样本、无文件 URL 形态可枚举，无正样本即无对照
- 报错信息泄露：无框架栈 / 存储绝对路径 / 内部主机名；应用层统一走 GeneralResponseInfo 信封，nginx 413 只暴露 "nginx"

## 若要重开，唯一有意义的证伪条件
① 出现任一非 422/非 413 的 2xx；② 响应体/头回吐文件 URL、对象 key、存储域名；③ 同一文件在不同账号下结果分叉；④ 上传后任一端点回显图片地址。