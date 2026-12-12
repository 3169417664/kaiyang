# game.poppnmtm.xyz 客服工单附件「private」匿名可读

## 结论
客服工单附件（`/api/v1/player/support/upload`，attach 类别，无 `category` 参数）被服务端写入
对象存储的 `/private/support/<uid>/<date>/<uuid>.<ext>` 前缀，前端源码按 `public_url` 空值判定
`isPrivate=true` 且不把 URL 回显到页面——业务语义明确是「私有附件」。但对象存储/CDN 侧对该前缀
**不做任何 token / 签名 / Referer / IP 校验**，任意无凭据会话 GET 即 200 返回原文件。
本质：仅靠 UUID 保密的能力型 URL（capability URL），不是真正的访问控制。

## 前置
- 目标玩家端可达；任意玩家身份即可（游客 `POST /api/v1/player/support/guest-session` 拿 token，
  不必用正式号）。
- 若站点启用加密会话（ECDH-ES handshake → `X-Session-Id`，body 为 JWE dir+A256GCM），
  先完成握手；明文 JSON 在该实例部分接口也可直打。
- 上传文件必须通过扩展名白名单 + 真实图片解码（jpg/png/gif/webp），改后缀无效。

## 步骤 1：上传探针附件
```
POST https://game.poppnmtm.xyz/api/v1/player/support/upload
Authorization: Bearer <TOKEN>
X-Session-Id: <SID>
X-Device-Id: dev-xxx
Content-Type: multipart/form-data

--b
Content-Disposition: form-data; name="file"; filename="probe.png"
Content-Type: image/png

<valid PNG bytes>
--b--
```
响应：
```
200 {"code":0,"data":{
  "url":"https://image.scsjjc.com/private/support/<uid>/<date>/<uuid>.png",
  "key":"support/<uid>/<date>/<uuid>.png",
  "content_type":"image/png"}}
```

## 步骤 2：新会话匿名回读（核心判据）
```
GET https://image.scsjjc.com/private/support/<uid>/<date>/<uuid>.png
# 全新 curl，无 Cookie、无 Authorization
```
实测响应：
```
HTTP 200
content-type: image/png
content-disposition: inline
access-control-allow-origin: *
（无 x-content-type-options，无 content-security-policy）
```
字节与上传一致 ⇒ 私有附件失效成立。
`access-control-allow-origin: *` 意味着任何第三方页面 JS 也能跨域读取该附件。

## 步骤 3：反证（排除目录开放）
```
GET https://image.scsjjc.com/private/support/<uid>/<date>/
→ 404（无目录列举）
```
⇒ 暴露面仅限「已获得 URL 的第三方」，属 capability URL 型泄露，定级 low。

## 旁证：前端语义确为 private
前端 chunk `upload-*.js` 中：
```js
o = !public_url ? { isPrivate: true, ... } : {...}
```
private 分支不回传 `url`，仅在工单里以内部 key 引用 —— 说明运营方认为该附件不可公开访问。

## 失败排查
| 现象 | 原因 |
|---|---|
| 返回 200 但 `url` 为空、只有 `key` | 前端按 private 处理，用 `key` 自拼 CDN 前缀重试 |
| 401/403 | token 过期，或未在同一会话完成 ECDH 握手（缺 `X-Session-Id`） |
| 400/415 | 非真实图片（白名单 + 图片解码双校验） |
| 匿名 GET 403 / 带过期签名参数 | 该 CDN 确实做了私有读签名，此结论不成立，收手 |

## 影响
工单附件常含充值凭证、身份证/银行卡截图、聊天截图。URL 一旦出现在：客服转发的工单链接、
第三方统计/日志、共享聊天、Referer 外带、图片代理缓存，即等同公开。结合 `Access-Control-Allow-Origin: *`，
可在任意恶意页面用 fetch 直读。
