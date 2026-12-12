## 判据
1. 目标是 WordPress，业务数据以自定义文章类型(CPT)落库（常见触发线索：响应头 x-litespeed-purge 含 `PT.<cpt名>`、归档页 body class `post-type-archive-<cpt>`）。
2. REST 侧：`GET /wp-json/wp/v2/types` 匿名可读时列出全部公开 CPT；但业务 CPT 常未 `show_in_rest`，`/wp-json/wp/v2/<cpt>` 返回 404 rest_no_route。
3. REST 404 ≠ 不可读：若注册 CPT 时 `public=true, has_archive=true`，前端归档 `/wp-json` 之外的 `/<cpt>/` 就是匿名全量读取面。

## 打法
1. `GET /<cpt>/` 看分页上限（`/page/N/` 最大值）与每页条数。
2. 逐页爬取（限速 ≥2s 防 CF WAF），正则提取 `href="https://site/<cpt>/<slug>/"`（排除 `page/`）去重。
3. slug 即业务字段：本例 `sell-<amount>-by-<seller>`，slug 解析出 amount_raw/seller 两列；非标准 slug（如 sell-btc-100-by）说明字段是自由文本拼接。
4. 行级补充字段：单页 body class `postid-<ID>` 给 WP post ID；`datetime="..."` 给创建时间；正文通常为空。
5. 行数交叉验证：`GET /?p=<post_id>` → 301 Location 给出该 ID 对应 slug（顺序 ID 可枚举）；注意 WP ID 有跳号（attachment/revision 占用），404 不代表表空，行数以归档去重计数为准。
6. 产物：结构化 JSON/CSV 落盘（slug/amount/seller/url/id/date）。

## 坑
- REST types 里看不到的 CPT 不等于公开面不存在——先看归档 URL 再下结论。
- 归档里会混入安全测试写入的行（若同站还有匿名写通道），统计时按明显测试值（999999/zzprobe 类）单独标记，别污染真实数据画像。
- CF 前置下页面 HTML 很大（400KB+），别整页入库，只抽链接。
- 归档页数会随写入增长（本例 23→24 页），复测时先重新取分页上限。

## 本例实测（2026-11-05, mygiftocash.com）
24 页爬取 2.5s/页 ≈ 60s，229 条去重交易（130 卖家，金额 0~999999），导出 json/csv；/wp-json/wp/v2/bp2p_trade → 404 rest_no_route；/wp-json/wp/v2/types → 200 列 15 个公开 CPT。