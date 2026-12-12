适用场景：WordPress 插件 readme.txt / CHANGELOG 被 404 或被拦截，但插件前端资源仍在页面加载，需要定版以判断 CVE 是否适用。

要点：
- 插件前端 JS/CSS 的 ?ver= 参数通常是 wp_register_script/wp_enqueue_style 里硬编码的（如 trustpilot-reviews 恒为 1.0），不能当插件版本。
- 用资源文件的 md5/sha256 与 wordpress.org 各版本发布包中同名文件比对，逐字节一致即锁定当时构建；把"一致的版本集合"与"不一致的最近低版本"夹出区间。
- 官方包地址：https://downloads.wordpress.org/plugin/<slug>.<version>.zip；版本清单：https://api.wordpress.org/plugins/info/1.0/<slug>.json（versions 字段）。
- 相邻版本若只改 PHP（diff -rq 两个解包目录可确认），静态资源无法继续细分，只能给区间，别硬报精确版本。
- CDN 长缓存注意：cf-cache-status HIT + max-age 一年时，资源内容可能是旧构建；但若内容命中新版本包，说明站点至少部署过该构建。
- 定版后回到源码 diff 找修复点（本例 3.6.0 给 wp_ajax_get_signup_data handler 补 current_user_can('manage_options')，即 CVE-2025-57997 修复），再在目标上做匿名/低权实测确认可达性。