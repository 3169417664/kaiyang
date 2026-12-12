## 判定步骤（零投递）
1. GET https://bands.com/login/ → 200 / 60937B；主题版登录卡片，`<form name="loginform" action="https://bands.com/wp-login.php" method="post">`，字段 log/pwd/rememberme/redirect_to + 隐藏 hpod_login_nonce（两次 GET 均为 965a63794a，静态非会话值）。
2. GET https://bands.com/account/ → 302，`location: https://bands.com/login/?redirect_to=...`，x-redirect-by: WordPress。
3. GET https://bands.com/wp-login.php?action=login → 200 / 7195B，原生 WP loginform（log/pwd/wp-submit/testcookie）。
4. GET /xmlrpc.php → 405（nginx, allow: POST）；POST wp.getUsersBlogs → 403「Access to XML-RPC is disabled on this site.」

## 结论
- /login/ 是 wp-login.php 的主题皮，POST 直投同一 handler；/account/ 只是 302 到 /login/。
- xmlrpc.php 被站点边缘显式关闭，不可作为独立认证入口。
- 因此可记账口令提交桶只有 2 个（wp-login.php、/get/?offer=join），吞吐上限 = 键数 × 2 通道 × 5/窗；不要重复派发「找第三入口」类意图。
- 未触碰 watch.bands.com（Vimeo OTT /login.json，独立 host、独立口令栈）。
