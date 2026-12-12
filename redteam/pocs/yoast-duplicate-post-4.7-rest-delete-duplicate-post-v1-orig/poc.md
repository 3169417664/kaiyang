# 判据修正（negative）

路由索引（权威）：GET /wp-json/duplicate-post/v1 → 只有
- GET  /duplicate-post/v1
- DELETE /duplicate-post/v1/original/(?P<post_id>\d+)

实测矩阵（bands.com, DP 4.7, WP 7.1.4）：
| 身份 | 方法/id | 结果 |
|---|---|---|
| 匿名 | DELETE 99999999 | 404 rest_post_not_found「Post not found.」(80B) |
| 订阅者+有效 X-WP-Nonce | DELETE 99999999 | 404 同上 |
| 匿名 | DELETE 1 (hello-world) | **403 rest_forbidden「You do not have permission to edit this post.」(105B)** |
| 订阅者+nonce | DELETE 1 | 403 同上 |
| 匿名 | DELETE <published hpod_video id> | 403 同上 |
| 匿名 | GET / POST 同路径 | 404 rest_no_route |

结论：rest_post_not_found 是 handler 内 get_post() 失败分支（插件自有文案），权限检查 current_user_can('edit_post',$post_id) 在其后执行。检查顺序 = 存在性 → 能力，故「不存在 id 返回 404」不代表越权。
副作用：真实 post 上被 403 拦下，未执行 delete_post_meta('_dp_original')，无越权写。
附带：该顺序构成 post-ID 存在性 oracle（403=存在 / 404=不存在），但已发布对象 id 本已公开，增量低。
