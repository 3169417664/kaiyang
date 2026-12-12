路由存在性 oracle（laogou.org 主站实测，可推广到同形态 gin+SPA 站）：
1) gin NoRoute：HTTP 404 + 18B 纯文本 "404 page not found" = 路由不存在。
2) 挂鉴权组：HTTP 200 + body {"status_code":401,"msg":"<文案>","request_id":<uuid>} —— 文案三态：缺少 Authorization header(116B，路由存在未带头) / Authorization header 格式错误(122B，Bearer 语法错) / 无效的 token(104B，token 解析或验签失败)。注意 HTTP 状态码恒 200，判路由不能看状态码只能看 body status_code/size。
3) SPA 回退：200 + index.html（与根路径 md5 相同）= 前端路由接管，非独立页面。
laogou.org adminAuth 实测阴性矩阵（勿重复）：同 payload alg:none、HS256 key=secret/123456/空、全 0 签名共 5 变体 + 有效用户 JWT（用户门 /api/v1/me/2fa/status 200 阳性对照）→ 全部统一「无效的 token」；替载体 Cookie token=/X-Admin-Token/?token=/X-API-Key 全部仍「缺少 Authorization header」→ 只解析 Authorization 头。/api/v1/admin 下仅 users/orders/products/settings/categories/banners/posts/payments/gift-cards 9 子路由存在且统一挂鉴权，stats/dashboard/logs/config/system/shop/裸根 404。
判据价值：阳性对照（同 token 打用户门 200）+ 变体全灭即可区分「签名校验层拒绝」vs「格式层拒绝」，避免把统一文案误判为可绕。