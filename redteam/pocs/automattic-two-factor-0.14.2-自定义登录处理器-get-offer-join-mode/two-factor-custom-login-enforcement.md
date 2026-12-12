## 适用
WordPress + Automattic Two Factor 插件（本例 0.14.2）+ 站内另有自定义登录入口（主题/漏斗/会员插件）时，判断第二因子是否只在 wp-login 生效。

## 前置
- 自建低权账号（subscriber 即可，profile.php 可访问 2FA UI）。不要用共享/他人账号。
- 启用 2FA 的真实路径（Two Factor 0.14.x）：
  1) GET /wp-admin/profile.php → 取 `_wpnonce`（update-user_<id>）、`_nonce_user_two_factor_options`、wpApiSettings.nonce、user_id；
  2) 启用 Email provider：POST /wp-admin/profile.php
     action=update & from=profile & checkuser_id=<id> & _wpnonce=<..> & user_id=<id> &
     _nonce_user_two_factor_options=<..> & _two_factor_enabled_providers[]=Two_Factor_Email
     ⚠ 必须提交 `_two_factor_enabled_providers[]` 字段：空值=停用全部；字段整体省略=无操作（仍 302 updated=1，状态不变）。
  3) 备用码：POST /wp-json/two-factor/1.0/generate-backup-codes {"user_id":<self>} + X-WP-Nonce:<wpApiSettings.nonce> → 200 {codes:[…10…],remaining:10}（仅本人 id 放行，他人 403，见既有 fact）。
  4) 可选 TOTP：POST /wp-json/two-factor/1.0/totp {user_id,key,code,enable_provider:true}，key 取自 profile 页 #two-factor-totp-key。

## 测试与判据
A. 自定义入口（本例 POST https://<host>/get/?offer=join，body: choice=join&mode=signin&log=<user>&pwd=<正确口令>&<站点自己的 anti-bot nonce/ts>）
   - 阴性/合规：HTTP 200、无 Location、body 含 <form … action="https://<host>/wp-login.php?action=validate_2fa">、hidden provider=Two_Factor_Email、wp-auth-id=<id>、wp-auth-nonce、authcode 输入框。
   - 该响往往会 Set-Cookie wordpress_sec_*/wordpress_logged_in_*（形如 user|exp|token|hmac），随后同一响应再发 wp_clear_auth_cookie 同名的 Max-Age=0 删除项。**必须手工回放这些 cookie 原值**：
     curl -H "Cookie: wordpress_logged_in_<hash>=<v>; wordpress_sec_<hash>=<v>" https://<host>/wp-admin/profile.php  → 期望 302 到 wp-login（reauth）
     curl -H "Cookie: …" https://<host>/wp-json/wp/v2/users/me → 期望 401 rest_not_logged_in
     若任一返回 200 并渲染该账号 → 说明 2FA 前就签发了有效会话，按绕过上报。
B. 正控 wp-login：GET /wp-login.php（拿 wordpress_test_cookie）→ POST log/pwd/wp-submit/redirect_to/testcookie=1 → 期望 200 + 同一 validate_2fa 页（provider=<您启用的>）。
C. 回滚 + 因果对照：POST profile.php 带空 `_two_factor_enabled_providers[]=` → 302 updated=1，复读复选框应全 unchecked；再跑一次 A 步同一账号同一口令 → 期望 303（或 302）+ wordpress_logged_in，profile.php 200。差异只由 2FA 决定。

## 实测结果（bands.com 2026-11-11）
A=200/4303B validate_2fa 页、回放 cookie 302 reauth + 401；B=200/5075B 同页；C=303 + 完整会话。→ 自定义登录处理器不绕过 Two Factor 0.14.2。
注意：插件 REST 命名空间 two-factor/1.0 的对象级校验已在同站单独验证有效（他人 user_id 一律 403），与本条无关但同属该插件面。
