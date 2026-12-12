# 结论（阴性）：content/qa-content 无匿名 wp_rest nonce 泄漏源

## 制品×nonce 矩阵（grep wp_rest|wpApiSettings|_wpnonce|"nonce"，全部 0 命中）
- /wp-json/ 根：content 828318B（831 路由）、qa 873983B（846 路由）、money.com 828318B —— 唯一 "nonce" 是 /jetpack/v4/verify_xmlrpc_error 的参数名
- wp-login.php：content 4801B、qa 6391B（qa 版引 jetpack-sso-login.js）
- 主题 404 页：content /api/wp-json/ → 54KB money2018 主题页（注意 content.money.com/ 与 ?p=/?s= 是 0 字节 404，边缘行为不一致）
- 主题 JS：time-tracking.js、one-offs/ad_blocker_articlepage_collapse.js、_static 聚合包 1.2MB
- 数据面：wp/v2/media、tempo/v1/documents 响应体
- admin-ajax：?action=rest-nonce → 400 "0"（核心无 nopriv 变体）；?action=heartbeat → 200 {"wp-auth-check":false}（不含 nonce）
- 响应头无 X-WP-Nonce；wp-json 根 x-cache: EXPIRED

## nonce 语义（可直接复用）
- 任意 X-WP-Nonce: deadbeef01 → 403 {"code":"rest_cookie_invalid_nonce","message":"Cookie check failed"}（WP core rest_cookie_check_errors 在 permission_callback 之前执行）
- 不带 nonce 才进 handler：
  · tempo/v1/article-sponsorships {article_slug,pkg_slug} → 400 {"status":"error","message":"Missing headers"}（content 与 qa 一致）
  · apple-news/v1/publish {id:不存在} → 404 apple_news_bad_post_id；真实 ID → 401 apple_news_failed_cap_check（handler 内 capability 生效）
  · apple-news get-settings/sections → 200 []；user-can-publish/{id} → 200 {"userCanPublish":false}
  · money_wp_posts/v1/received → 401 {"error":"Request failed.","status":"fail"}
  · jetpack/v4/site/cache/flush → 401 rest_forbidden
  · qa money-wp-mcp/v1/tools/* → 401 flagship_mcp_unauthorized（Bearer）；其 GET /tools 目录匿名 200

## 判读要点
400/404 业务错误只说明"handler 被执行"，不等于鉴权通过；本案所有可达 handler 内部仍有 cap/Bearer/header 门，未出现"仅 CSRF 校验、无 capability"的放行点。tempo 的 "Missing headers" 与 X-WP-Nonce 的等价关系不可用差分证明（任何 nonce 都先被 core 403 拦）。

## 顺带（只读）
wp/v2/media 匿名可读，泄露编辑者数字 ID（190097884 / 190097835）与完整附件 description HTML；status 全 inherit、post=null，无未发布正文。

## 旁路线索
qa-content 有 /wp-json/oauth2/v1/oauth/{register,authorize,token,revoke} + money-wp-mcp/v1（Bearer），若拿到任意 WP Application Password 可换 MCP token 写旗舰内容（另一条链）。