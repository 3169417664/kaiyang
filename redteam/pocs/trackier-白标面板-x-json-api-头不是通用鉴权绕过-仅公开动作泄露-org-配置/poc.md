## 适用条件
Trackier 白标租户面板 app.<tenant>.trackier.io（PHP + SwiftMVC），存在 `/publisher/sendVerificationCodeToEmail.json` 等 `.json` 公开动作。

## 判据（匿名，伪造 PHPSESSID 即可）
- 公开动作匿名 200 JSON 且内嵌 org/pref：`/publisher/sendVerificationCodeToEmail.json`(5922B)、`/publisher/loginr.json`(5817B)、`/publisher/register.json`(9656B)、`/publisher/forgotpassword.json`(9968B)、`/advertiser/register.json`(8388B)、`/auth/login.json` `/login.json`(8398B)、`/insight/state.json`(5817B)、`/publisher/getorg.json` `/advertiser/getorg.json` `/admin/getorg.json`(5805B)。
- 受保护动作带同一头仍被拦：`/publisher/account.json` `/publisher/index.json` `/admin/index.json` `/advertiser/index.json` → `302 Location: /loginr.html?to=<base64(path)>`；未知动作 → 应用 404（2383B）。

## 结论（已证否路线）
不要指望 `X-JSON-API: SwiftMVC` 绕过面板鉴权去读面板数据。它只能拿到租户配置（org._id、manager_id、追踪域名清单、plan/features、供应商邮箱），`af_sk`/`af_exp` 为 null，ssoConfig 无 client_secret，响应无 Set-Cookie，__token 为会话绑定 CSRF token。无数据面/接管价值；遇到该面板应转向公开动作的枚举与业务逻辑，而不是鉴权绕过。

## 实测命令
curl -sk "https://app.investingcom.trackier.io/publisher/sendVerificationCodeToEmail.json" -H "X-JSON-API: SwiftMVC" -H "X-Requested-With: XMLHttpRequest" -b "PHPSESSID=deadbeefdeadbeefdeadbeef00"