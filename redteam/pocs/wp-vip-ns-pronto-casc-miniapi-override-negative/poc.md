命名空间路由（content 831 / qa 846 条路由中本族 19 条）：
- money_wp_posts/v1: GET /posts(latest,id,page,size)→401；POST /received(buffer_ids)→401
- tempo/v1: GET /documents(path,page,count,excluded,taxonomy,vocabulary,term,authors)→404 {"status":"error","data":"404 Not Found"}；POST /article-sponsorships→400 参数级
- pronto/v1: GET /posts(cat,category_name,tag_id,tag,page)→200 已发布摘要；GET /posts/{id}→200 完整文章组件 JSON（10-27KB）；GET /posts/{id}/{gallery:[a-z]+}→200 仅改 cType=article→gallery
- casc/v1: GET /verticals、/companies→200 []
- tdc/v1: GET /team-settings→200 44KB 署名名单无 email；GET /campaign-configs→200 8KB campaign 配置无凭据
- mini-api/v1: GET /index/{id}、/methodology/{id}、/sublist/{id}（qa 另有 /profile/{id}）→404，content 报 mini_api_invalid_post_type，qa 不存在的 id 报 mini_api_post_not_found、真实已发布 id 仍 invalid_post_type；?path=article|posts 无变化

写面判据（qa 实测）：
- POST /tempo/v1/article-sponsorships {} → 400 {"status":"error","message":"Article Slug parameter is missing"}；body {"article_slug":"x"} 或 query article_slug=x → 400 "Sponsorship Package Slug parameter is missing"；再补 sponsorship_package_slug/package_slug/sponsor_slug/sponsorship_package_id（body+query）仍停同一条 400 → handler 匿名可达但参数名未命中，0 次 2xx
- POST /tdc/v1/team-settings、/casc/v1/verticals、/pronto/v1/posts/{id}、/money_wp_posts/v1/posts 叠加 X-HTTP-Method-Override: PATCH/PUT → 全部 404 rest_no_route，与无 override 裸 POST 一致