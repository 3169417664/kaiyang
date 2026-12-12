# 结论（阴性）：补参后 0 条匿名可写；400 类盲区封口

## 补参后的真实能力码（qa-content 为主，content 抽验同构）
- POST /wp/v2/templates、/wp/v2/template-parts、PUT templates/{slug} → 401 rest_cannot_manage_templates
- POST /wp/v2/menus {"name":...} → 401 rest_cannot_create；PUT menus/不存在 id → 404 rest_term_invalid
- POST /wp/v2/menu-items / navigation / font-families / moneylongform → 401 rest_cannot_create
- POST|PUT /wp/v2/widgets、/wp/v2/sidebars/sidebar-1 → 401 rest_cannot_manage_widgets
- POST /wp/v2/settings {"未知key":"x"} → 401 rest_forbidden
- POST /wp/v2/plugins → rest_cannot_install_plugin；PUT /wp/v2/plugins/zz-nonexistent/zz {"status":"inactive"} → rest_cannot_manage_plugins
- POST /wpcom/v2/jetpack-ai/mcp-settings {"mcp_abilities":[]} → 401 rest_forbidden（与 bands.com 同型，证明 400→401 分叉）
- POST /jetpack/v4/import/{menus,templates,template-parts,global-styles,custom-css,pages,media} → 401 rest_forbidden
- POST /jetpack/v4/plugins {"slug":...} → invalid_user_permission_activate_plugins
- ti-api/v1/categories、/money_section → 401 rest_cannot_create
- money-wp-mcp/v1/tools/{flagship_data_manage,money_post_clone} POST → 401 flagship_mcp_unauthorized "Bearer token required"
- oauth2/v1/oauth/register → 401 rest_forbidden（需管理员 Application Password）
- oauth2/v1/oauth/token：client_credentials → 400 unsupported_grant_type；authorization_code+假 client → 401 invalid_client "unknown client"
- oauth2/v1/oauth/authorize {"response_type":"code","client_id":"zz"} → 400 invalid_client "unknown client_id"

## 404 类不等于门缺（要用真实对象复核）
- PUT /wp/v2/money_article/999999999 → 404 rest_post_invalid_id（get_post 先跑）
- 真实 id：GET /wp/v2/money_article?per_page=1 → 6003525；PUT /wp/v2/money_article/6003525 {"zz_probe":"x"} → **401 rest_cannot_edit**（仅未知字段体，不会真改内容）
- POST /wp/v2/global-styles/999999999 → 404 rest_global_styles_not_found；GET /wp/v2/global-styles → rest_no_route

## 新机制事实
1) **X-HTTP-Method-Override 被服务端采纳**：POST /wp-json/wp/v2/menus {"name":...} → 401 rest_cannot_create；同体加 X-HTTP-Method-Override: PUT → **404 rest_no_route**；POST /wp-json/ 加同头 → 200 索引。改方法不改权限。`?_method=` 参数不生效。
2) **money_page / money_collection / money_collectionpost 集合写路由未注册**：POST /wp-json/wp/v2/{三者} 在 content 与 qa 均 404 rest_no_route（索引中只有 revisions/autosaves 子路由与 ti-api 只读视图）。
3) batch/v1：内嵌 POST /wp/v2/menus → 207 + 内嵌 401 rest_cannot_create（子请求独立鉴权）；内嵌 templates → 400 rest_batch_not_allowed。

## 结论与后续
写面仍缺 edit_theme_options / edit_themes 级凭据或 money-wp-mcp Bearer；本轴无需再派发。唯一可续探索的旁线：oauth2 client_id 存在性 oracle（invalid_client vs 其它错误）可枚举已注册 client，若有公开 client_id/secret 即可换取 MCP Bearer。
