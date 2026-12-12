# Sub2API v0.2.20a（api.laogou.org）Turnstile 真实浏览器验证阴性

## 结论
在真实浏览器（Xvfb headed Chromium、标准 UA、无隐身补丁）下，注册页 Turnstile widget 能渲染（hidden input 存在）但 3 次页面加载 ×40s 内不产出 cf-turnstile-response，也无 callback/error-callback/expired 事件；网络层无失败。表现为 managed challenge 未完成/等待人工交互，而非明确错误码拒绝。结合后端分支，用户态注册-登录链路自动化闭环死锁。

## 关键回显（2026-11-14）
- POST /api/v1/auth/register {"email":..,"password":..,"verify_code":""} → 400 {"reason":"TURNSTILE_VERIFICATION_FAILED"}
- POST /api/v1/auth/register {... "verify_code":"123456"} → 400 {"reason":"INVALID_VERIFY_CODE"}（跳过 Turnstile，进入码校验）
- POST /api/v1/auth/send-verify-code {... "turnstile_token":"XXXX.DUMMY.TOKEN"} → 400 {"reason":"TURNSTILE_VERIFICATION_FAILED"}
- 浏览器侧 probe：{"tokens":[],"errs":[],"inputs":[0],"iframes":[]}，requestfailed=[]

## 环境坑（可复用）
brunhild.challenges.cloudflare.com 在本环境只有 AAAA（无 A），IPv4-only 出口代理 CONNECT 返回 502 / ERR_TUNNEL_CONNECTION_FAILED。临时 hosts 映射 104.18.95.41 后 curl /cdn-cgi/trace 200（colo=LAX），即可让 challenge 帧加载。测后删除并 resolvectl flush-caches。
Playwright 要把记录代理显式传入 launch(proxy=...)，从 HTTPS_PROXY 解析 user/pass；仅靠环境变量会 407 / ERR_INVALID_AUTH_CREDENTIALS。

## 前端事实
RegisterView 调 Le.register({email,password,turnstile_token})；email_verify_enabled=true 时把 {email,password,turnstile_token} 存 sessionStorage 后跳 /email-verify 才发码。CaptchaChallenge 组件在 siteKey 非空时调用 window.turnstile.render（callback/expired-callback/error-callback）。settings/public: turnstile_enabled=true, site_key=0x4AAAAAAFWiVsvNzOFRYLgj, channel_monitor_enabled=true(mode=custom, show_quota=false)。

## 证伪
换真 Windows Chrome + 住宅 IP + 人工点击能出 token → 说明卡的是环境指纹/出口而非策略。