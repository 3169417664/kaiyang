# BitXEX /uc/u/file/upload 上传件落公有 S3 桶、对象永久匿名可读（KYC 证件同路径）

## 一句话

用户中心的上传接口 `/uc/u/file/upload` 在**已登录**前提下把文件写入平台自有 S3 桶
`t25xex.s3.ap-southeast-1.amazonaws.com` 的 `user/` 前缀，服务端生成对象键并回直链。
对象是 **匿名可读**：零 Cookie、零 Authorization、无签名参数、无 TTL，谁拿到 URL 谁就能永久读。
实名认证（KYC）表单的 `idNoImg` / `idNoImgBack` 就走这个上传通道，所以**身份证件材料与普通图片同桶同权限**。

对照：同一桶在同目标另一条上传面 `/otc/commons/upload` 被用于 SVG 执行链（kb#30629，high/file-upload）。
那条讲的是「内容可执行」，本条讲的是「对象无鉴权」，两条互不替代。

## 0. 前置条件

1. 任意可自助注册的普通账号，登录后拿到 `token`（JWT）。实测 `kycLevel=0` 亦可。
2. 请求头：`version: 2.0.0`；`Cookie: token=<JWT>`（或 `Authorization: Bearer <JWT>`）。
3. 一张 1x1 无害 PNG（用于证明链路，不要用真实证件）。
4. 执行机有系统代理时必须 `--noproxy '*'` / `requests(trust_env=False)`，否则 multipart 会被中间层改写 → 假阴性。
   域名被出口拦时：`curl --resolve www.bitxex.cloud:443:<源站IP>`，或用 `-H 'Host: www.bitxex.cloud'` 打源站 IP。

## 1. 上传，拿对象直链

```http
POST /uc/u/file/upload HTTP/1.1
Host: www.bitxex.cloud
Cookie: token=<JWT>
version: 2.0.0
Content-Type: multipart/form-data; boundary=X

--X
Content-Disposition: form-data; name="file"; filename="base.png"
Content-Type: image/png

<1x1 PNG 字节>
--X--
```

```json
HTTP/1.1 200
{"code":0,"msg":"success","data":"https://t25xex.s3.ap-southeast-1.amazonaws.com/user/2026111816511059352000240.png"}
```

- 字段名固定 `file`；对象键由服务端生成（`user/<时间戳+随机+序号>.<ext>`），不可预测。
- 回包 `data` 就是最终直链，无需再调别的接口。

等价的 curl：

```bash
curl -sk --noproxy '*' -X POST 'https://www.bitxex.cloud/uc/u/file/upload' \
  -H 'Cookie: token=<JWT>' -H 'version: 2.0.0' \
  -F 'file=@base.png;type=image/png'
```

## 2. 主判据：零凭据回读

```bash
U='https://t25xex.s3.ap-southeast-1.amazonaws.com/user/2026111816511059352000240.png'
curl -sk --noproxy '*' -D - -o /dev/null "$U"
```

期望（实测）：

```
HTTP/1.1 200 OK
Server: AmazonS3
Content-Type: image/png
Content-Length: 70
x-amz-version-id: 4Td95bS8zezSHjlMg8F8SIZk6R6KKxs
```

（另一次原始记录为 `4tTd95bS8zezSHjlMg8F8SIZk6R6KKxs`，大小写前缀以实际回包为准——只要回包带这个头，就说明桶开启了版本控制。）

判定成立需要**同时**满足：

1. 状态码 200，且 `Server: AmazonS3`（确认是对象存储直连，不是应用层代理）；
2. **没有** `Content-Disposition` / `X-Content-Type-Options: nosniff` / CSP —— 说明平台没做防内联保护；
3. URL 里**没有** `X-Amz-Signature` / `X-Amz-Expires` 之类查询参数 —— 即不是预签名临时链接；
4. 请求全程没有携带任何 Cookie / Authorization，且可换出口 IP 重现（排除会话/IP 绑定）。

> 关键差异点：**「桶不可列」不等于「对象不可读」**。本目标桶根列举 403，但已知 key 的对象依旧 200。

## 3. 证明 KYC 证件就落在这个桶

实名认证提交体直接引用第 1 步拿到的 URL：

```http
POST /uc/u/user/identity/auth HTTP/1.1
Host: www.bitxex.cloud
Cookie: token=<JWT>
Content-Type: application/x-www-form-urlencoded

realName=Testuser&idNo=<REDACTED>&idType=1&authType=1&country=CN&idNoImg=https://t25xex.s3.ap-southeast-1.amazonaws.com/user/2026111816511059352000240.png
```

```json
{"code":0,"msg":"success","data":true}
```

随后 `GET /uc/u/user/infos` → `idNoStatus=2`（已提交/待审）。

结论：证件材料用的就是同一上传接口、同一桶、同一 ACL，文件中不含任何按对象粒度的鉴权。

> 实操注意：这一步会真实生成一条实名记录，测试账号不要用真实身份信息；若只为确认字段归属，
> 更稳妥的做法是在前端抓一次正常 KYC 表单提交，看 `idNoImg` 是否就是 `/uc/u/file/upload` 的返回值。

## 4. 边界（必须做，避免把危害夸大）

| 请求 | 实测结果 | 含义 |
|---|---|---|
| `GET /?list-type=2&prefix=user/` | 403 AccessDenied | 桶不可列举 |
| `GET /?acl`、`GET /?policy` | 403 | 读不到 ACL/策略 |
| `PUT` / `DELETE` 已存在或新 key | 403 | 不可写、不可删 |
| 已知 key 的匿名 `GET` | 200 | **对象级匿名可读（漏洞点）** |
| 回包 `x-amz-version-id` | 存在 | 桶开启版本控制 |

关于历史版本：回包带 `x-amz-version-id` 只证明版本控制开启；**历史版本是否同样匿名可读，需要拿到具体 versionId 才能验证，本条未实测该子项**，报告中按"潜在叠加风险"写，不要写成已验证。

## 5. 失败常见原因

| 现象 | 原因 | 处置 |
|---|---|---|
| `403` / 「登录失效」 | 缺 JWT，或漏 `version: 2.0.0` | 补 cookie/头；直连 `--noproxy '*'` |
| 上传 `code:0` 但对象 GET 403 | 该部署对象 ACL 为 private，或直链走 CDN 签名 | 本条不成立，按预签名临时 URL 定性 |
| GET 200 但带 `Content-Disposition: attachment` | 加了下载语义 | 仍算匿名可读，但不要报"可内联执行" |
| 拿到带 `X-Amz-Expires` 的 URL | 属正常的预签名临时链接 | 不是本漏洞 |
| 换出口就 403 | 对象 ACL 其实绑定了 IP/Referer | 该路径作废 |
| 列举 403 就下结论"不可读" | 常见误判：public-read 通常是「禁列可读」 | 必须用已知 key 直接 GET 复核 |

## 6. 影响与定级

- 影响：认证用户上传的所有文件（含 KYC 证件正反面、手持照）落在匿名可读桶，URL 无过期。
- 泄露面：服务端日志、客服工单/聊天转发、第三方 Referer、浏览器历史、截图分享、CDN 缓存日志。
  一旦某个 URL 外流，任何人都能无限期读取，且平台侧无访问审计。
- 定级口径：单看"对象可读"是 medium；若能量化出真实证件 URL 外泄路径（例如客服后台裸链、邮件通知带直链），可上调。
- 修复方向：上传件写入私有前缀 + 回读走短 TTL 预签名 URL 或带鉴权的下载接口；
  对 `user/kyc/**` 一类前缀单独设桶策略拒绝匿名 GetObject；开 S3 Block Public Access；对已泄露对象做 ACL 回收。

## 7. 换一家交易所怎么复用

这是白标交易所上传面的通用形态，按三步打：

1. 从前端 JS 里找上传接口（常见 `/uc/u/file/upload`、`/otc/commons/upload`、`/chat/u/media/upload`），
   上传一张 1x1 PNG，看返回的直链是不是 `<bucket>.s3.<region>.amazonaws.com` 或自定义静态域。
2. 零凭据 GET 该直链，按第 2 节四条判据定性；注意区分"桶可列"（更严重）与"禁列但对象可读"（本条）。
3. 找到 KYC/证件字段（`idNoImg`、`idNoImgBack`、`certFront` 等）确认是否引用同一上传返回，
   若是则把危害从"任意文件公开"升级到"身份证件公开"。

同族阴性参考：basekx 的 `/uc/u/file/upload` 也落公有桶（kb#26767），但结论是桶无 CORS、不能跨源利用；
说明**同一路径在不同白标站上的桶 ACL 与 CORS 配置会不同，必须逐站实测**。