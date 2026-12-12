## 适用
WordPress 站点使用 RiPro-V5（约 10.x）主题，且 admin-ajax 的 zb_* nopriv handler 未做登录/能力校验。

## 判据
- 首页/任意页内联 JS 出现 "ajax_nonce":"<16位hex>"（wp_create_nonce('zb_ajax')）。
- POST /wp-admin/admin-ajax.php，body: action=zb_add_post_views&nonce=<N>&post_id=<任意整数>
  → {"status":1,"msg":"PID：<id> views +1"}
- 错 nonce / 无 nonce → {"status":0,"msg":"非法请求"}（证明拦截点只是 nonce）。
- action=zb_add_like_post 同理返回 {"status":1,"msg":"点赞成功"}。
- post_id 为站内不存在的 ID 仍返回 "views +1" → 无对象存在性校验，会生成 postmeta 孤儿行。
- post_id=0 返回 "PID：0 error"。

## 业务影响验证
取 ?orderby=views 的列表页做前后对照（加随机 query 破 CDN 缓存）：目标文章 views 精确 +N、名次上升。
实测 70 次匿名请求把 475462 从 243（#25）抬到 312（#9）。

## 源码定位
- inc/template-ajax.php：add_action('add_post_views')/add_action('add_like_post') 未传 type；add_post_views()/add_like_post() 仅 valid_nonce_ajax()+get_param。
- inc/template-tags.php：zb_add_post_views()/zb_add_post_likes() = intval(get_post_meta)+1 → update_post_meta。
- inc/template-assets.php：'ajax_nonce' => wp_create_nonce('zb_ajax')。

## 局限
写入仅限 meta_key=views/likes；未发现反序列化/模板/路径使用点，不能升级为命令执行或提权。无频率限制仅构成轻度资源消耗面。