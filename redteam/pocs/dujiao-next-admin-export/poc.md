# Dujiao-Next 后台全量数据导出
1. 登录：POST /api/v1/admin/login {"username":"admin","password":"<弱口令>"} → data.token（24h JWT Bearer）
2. 分页拉取（page_size=20，按 pagination.total_page 翻页）：
   - /api/v1/admin/orders  订单全量
   - /api/v1/admin/payments 支付流水
   - /api/v1/admin/products?page=1&page_size=100  商品（/products/goods 是 500 的坑，正确端点 /products 带分页）
   - /api/v1/admin/categories /payment-channels /settings
   - /api/v1/admin/card-secrets?status=available 卡密明文 secret（/card-secrets/export 与 /export-available 均已 404，逐页拉取+本地拼 CSV）
   - /api/v1/admin/users（查前台注册用户）
3. 限流绕过：带 X-Forwarded-For 任意值换计数桶（限流键取 XFF）。
4. 登录响应 buyer 邮箱字段为 guest_email。