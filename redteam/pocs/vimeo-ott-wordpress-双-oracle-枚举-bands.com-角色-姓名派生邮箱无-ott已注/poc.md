# 用途
判定某邮箱是否同时满足「Vimeo OTT 已注册」且「WordPress 账号不存在」，即 join 口令覆盖类 ATO 能否落到 OTT 站主后台的前置。

# 两个 oracle（均已在本靶实测）
1) OTT 注册判定：GET https://watch.bands.com/login (Accept: text/html) 取 _session cookie + meta[name=csrf-token]；POST https://watch.bands.com/login.json，头 X-CSRF-Token/Origin: https://watch.bands.com，体 {"email":E,"password":"<占位串>"}。401 + X-Runtime≥0.09s=已注册（bcrypt 分支），≈0.025-0.045s=未注册。不带 CSRF 会统一 422 无法区分，必须先取 token。
2) WP 账号判定：GET https://bands.com/wp-login.php 取 wordpress_test_cookie；POST 表单 log=E&pwd=<占位串>&testcookie=1&wp-submit=Log+In。响应 200 中 name="log" 的 value 回显=E 且 focus 为 getElementById("user_pass")=账号存在；value=""+focus user_login=不存在。

# 结论（bands.com）
25 个候选（records/info/support/digital/marketing/hello/contact/admin/bands @bands.com 与 @sumerian.com；dane/paul/swanson/danecollins 姓名与域变体）无一满足「OTT=是且WP=否」。
- @bands.com 侧全部两个 oracle 均为否。
- @sumerian.com 人名邮箱 dane@/paul@/swanson@ 为双栖（OTT 已注册且 WP 已存在），join 对 WP 已存在账号被拒，故不可用作 ATO 目标。
故该路径以实测关闭；除非出现新的「OTT=是且WP=否」候选，不要重复枚举同一批派生词。