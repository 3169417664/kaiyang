# 结论（阴性）：content.money.com 不存在能力门低于 edit_theme_options 的匿名 REST 写路由
# 2026-11-12 task#31 i21620 实测，全程无 Cookie/Token，body 只用 marker 不写真实数据。

## 全量扫描
routes 中 methods 含非 GET 且可实例化（剔除 (?P< 占位符）的写路由 149 条，空体匿名 POST：
401×74 / 400×70 / 500×3 / 403×1 / 404×1，**0 条 2xx-3xx**。
⚠️ 400 一律是 rest_missing_callback_param —— WP 的 WP_REST_Request::has_valid_params() 在
permission_callback 之前执行，所以 "400 缺参数" **不证明鉴权通过**，必须补齐必填参数才能看到真实授权回调。

## 补参后的能力码（直接可用）
- POST /wp/v2/menus {"name":"x"} → 401 rest_cannot_create（nav_menu 属 edit_theme_options）
- POST /wp/v2/templates|template-parts {"slug":"x"} 、PUT /wp/v2/templates/{id} → 401 rest_cannot_manage_templates
- POST /wp/v2/menu-items、/wp/v2/navigation → 401 rest_cannot_create
- POST|PUT /wp/v2/widgets、/wp/v2/sidebars/{id} → 401 rest_cannot_manage_widgets
- POST /wp/v2/settings、/akismet/v1/settings、/jetpack/v4/settings → 401 rest_forbidden
- POST /wp/v2/plugins → rest_cannot_install_plugin；/jetpack/v4/plugins → invalid_user_permission_activate_plugins
- POST /wp/v2/font-families {"font_family_settings":"{\"name\":..,\"slug\":..,\"fontFamily\":..}"} → rest_cannot_create
- POST /jetpack/v4/import/{menus,templates,template-parts,navigation}（unified_importer_id 必须 integer）→ rest_forbidden
- POST /wpcom/v2/jetpack-ai/mcp-settings {"mcp_abilities":[]} → rest_forbidden
- ti-api/v1 的 categories/tags/money_section/money_topic/time_section/time_topic POST → rest_cannot_create
- PUT /ti-api/v1/categories/1 → 401 rest_cannot_update；其余 404 rest_term_invalid 是 permission 内 get_term 先跑，不算放行

## 旁路同测
- staging.money.com/wp-json/ 与 content 逐字节一致（828318B，body url=content.money.com）→ 同一后端，无额外路由
- content.money.com/wp-json// 双斜杠同为 828318B → 边缘无归一化差异
- qa-content.money.com（873983B）：wp/v2 menus/templates 同样 401；新增 money-wp-mcp/v1（Bearer OAuth，missing_token/invalid_token）、oauth2/v1/oauth/*（register 需 admin Application Password，token 匿名 client_credentials → unsupported_grant_type）

## 建号面
content: /wp/v2/users 404 + /wp-login.php?action=register 403
qa-content: register 302 → ?registration=disabled；wp-login 200 仅 Jetpack SSO（不能自助建号）

## 自研静态 header 端点
POST /tempo/v1/article-sponsorships 依次要求 article_slug → pkg_slug → 其后 400 {"message":"Missing headers"}。
试 X-Tempo-Token/Authorization Bearer/X-Api-Key/X-Tempo-Auth/X-TI-Token/X-API-Token/X-Tempo-Client-Id/X-Client-Id/X-Signature 共 9 种自造头，回显不变 → 静态头白名单但头名非常见集合。

## 意图外线索
- POST /wp-json/vip/v1/search/dev-tools（需 url+query）疑似 SSRF/内部检索代理
- qa 的 oauth2 authorize+token 若拿到任意 WP Application Password 可换 MCP token 写旗舰内容
- money-wp-mcp schema 暴露自定义字段 money_meta_v2_config / money_meta_v2_data / relatedArticlesRef