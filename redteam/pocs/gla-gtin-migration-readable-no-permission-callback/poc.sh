#!/usr/bin/env bash
# ============================================================================
# Google Listings and Ads (GLA) —— /wp-json/wc/gla/gtin-migration
# READABLE 分支缺 permission_callback：匿名读取 GTIN 迁移状态
#
# 用法：T=https://<target> bash gla_gtin_migration_unauth_read.sh
# 前置：WP + 已激活 google-listings-and-ads；零凭据；--noproxy '*' 直连
# ============================================================================
set -u
T="${T:-https://<target>}"
UA="${UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36}"
U="$T/wp-json/wc/gla/gtin-migration"

echo "== 0) 出口自检：拿到业务 JSON 才继续（挑战页/HTML = 换出口或改直连）=="
curl -sk -m 20 --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download} %{content_type}\n' \
     "$T/wp-json/wc/gla"

echo "== 1) 主判据：匿名 GET（无 Cookie / 无 Authorization）=="
# 期望：HTTP 200 + Content-Type: application/json + {"status":"ready"}（或 started/completed/unavailable）
curl -sk -m 20 --noproxy '*' -A "$UA" -D - "$U" -o -
echo

echo "== 2) 阴性对照：匿名 POST（CREATABLE 分支有 permission_callback，必须被挡）=="
# 期望：401（无凭据）{"code":"rest_forbidden","message":"Sorry, you are not allowed to do that."}
# 若这里也返回 200，说明问题已扩大到写分支，结论要重写（并立即停止，避免真的启动迁移任务）
curl -sk -m 20 --noproxy '*' -A "$UA" -X POST -H 'Content-Type: application/json' -d '{}' \
     -o /dev/null -w '%{http_code}\n' "$U"

echo "== 3) 可选：持低权账号（Application Password / Basic Auth）再打一次 =="
# 低权账号 GET 仍 200 同 body；POST 期望 403（can_manage() 不通过）——同样只证明写分支鉴权正常
# curl -sk -m 20 --noproxy '*' -A "$UA" -u '<user>:<REDACTED>' "$U"

# ---------------------------------------------------------------------------
# 源码判据（google-listings-and-ads 3.10.0）
# src/API/Site/Controllers/GTINMigrationController.php :: register_routes()
#
#   $this->register_route(
#       'gtin-migration',
#       [
#           [
#               'methods'             => TransportMethods::CREATABLE,
#               'callback'            => $this->start_migration_callback(),
#               'permission_callback' => $this->get_permission_callback(),   // ← 有
#               'args'                => $this->get_schema_properties(),
#           ],
#           [
#               'methods'  => TransportMethods::READABLE,
#               'callback' => $this->get_migration_status_callback(),
#               // ← 没有 permission_callback 键，WP REST 默认放行
#           ],
#           'schema' => $this->get_api_response_schema_callback(),
#       ]
#   );
#
# 命名空间：BaseController::get_namespace() = "wc/{slug}"，PluginHelper::get_slug() = 'gla'
#          → 完整路径 /wp-json/wc/gla/gtin-migration
#
# ---------------------------------------------------------------------------
# 判据
#   ✅ 成立：匿名 GET 200 + application/json + body 仅有 status 字段（ready/started/completed/unavailable）；
#           同时匿名 POST 401、低权 POST 403 —— 缺失点被精确定位在读分支。
#   ❌ 不成立：GET 返回 401/403 rest_forbidden（版本已修或装了统一拦截 REST 的安全插件）；
#             body 里出现订单/优惠券/交付等业务字段（那是另一类问题，不是本条的纯状态读取）。
#
# 状态值的附带情报（源自 GTINMigrationUtilities::get_gtin_migration_status）
#   "unavailable" → WC < 9.2 或无 WC_Product::get_global_unique_id，或首装版本 > 2.8.7
#   "ready"       → WC >= 9.2 且 GTIN 字段在 core 可用、插件侧只读待迁移
#   → 于是 {"status":"ready"} 可反推目标 WooCommerce >= 9.2，属可用的版本指纹旁证。
#
# 常见失败原因（按出现频率）
#   1. 404 rest_no_route：插件未装/未激活；或 slug 非 gla（老版本/改名）；用 /wp-json/ 路由表确认。
#   2. 200 但返回 HTML / "Just a moment..."：走了代理或 UA 非浏览器串被 Cloudflare 挑战页顶替
#      —— 必须 curl --noproxy '*' 直连 + 桌面 UA，并先跑第 0 步自检。
#   3. /wp-json/ 被边缘层改写（520/404）：改打 /?rest_route=/wc/gla/gtin-migration。
#   4. GET 401：目标已打了补丁（READABLE 补上 permission_callback），本条失效。
#   5. 429/503：串行重试，间隔 >= 3s，不要并发。
#
# 影响边界（不要夸大）
#   仅泄露一个状态字符串，无写能力、无 PII、无订单/优惠券/交付数据 → low。
#   但可与其他 /wc/gla/* 路由一起做插件面测绘：GLA 控制器族里凡是 READABLE 分支漏写
#   permission_callback 的，都会以同样形态匿名可达，值得按同一 pattern 批量过一遍。