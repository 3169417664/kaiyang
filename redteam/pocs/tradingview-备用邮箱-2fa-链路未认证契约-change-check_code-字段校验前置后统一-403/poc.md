## 未认证契约（2026-11-05 实测）
- POST /accounts/sms-email/change/：仅 x-www-form-urlencoded（JSON 不解析→400 required）。字段校验早于鉴权：缺参 400 invalid_data；非法邮箱 400 "Please enter a valid email address"；合法邮箱（任意域、plus tag、长地址、多值）统一 403 login_required（52B）。GET/PUT/OPTIONS→405。语义=改「备用邮箱」，成功返回 sid+expiresAt。
- POST /accounts/sms-email/check_code/：仅校验 sid/code 两个 key 是否存在（sid 空串也算提供），随后统一 403 login_required；任意 sid 格式（UUID/abc/1/SQLi 串）无差异 → 无 sid/号码 oracle。JSON→400。GET/PUT→405。
- POST /accounts/two-factor/signin/{id}/：%7Bid%7D/1/abc/UUID/hex32/hex40/dotted/JWT-like/..%2f1 均 GET+POST 404 HTML（含假 partial_token cookie/表单），未认证不可达。
- 真实 2FA 族（chunk two-factor-flow）：POST /accounts/two-factor/status/、init/{totp|sms}/、register/{totp|sms}/、unregister/{totp|sms}/、refresh/reserve/ 均 403 login_required；whatsapp 与 app/email/google 后端 404。
## 同源闸门（edge，先于应用）
POST 无 Origin 且无 Referer→HTML 403 Forbidden（156KB）；仅 Referer 放行；Origin 白名单接受任意 *.tradingview.com 子域（含 https://evil.tradingview.com）、http scheme、:443 端口；拒绝 null / 后缀伪造 / 大写 / path 伪造。
## 登录态回捡点
sid 跨会话复用与过期前重放；check_code 错码阈值/锁定（前端 DailyRateLimitError 暗示按日限流）；change 到已占用邮箱的冲突回显；短信 2FA enroll 是否校验号码归属/回显掩码号；子域 Origin 放行 → 子域 XSS/接管后可 CSRF 改邮箱/2FA。