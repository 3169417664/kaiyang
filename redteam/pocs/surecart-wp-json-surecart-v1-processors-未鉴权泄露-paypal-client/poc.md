## 判据
未鉴权 `GET /wp-json/surecart/v1/processors` 返回 200 + 完整 processor 对象（含 paypal processor_data.account_id / client_id、live_mode、recurring_enabled、supported_currencies、approved、created_by）。

## 关键：先做这两步再定级（否则必误报 high/critical）
1) **公开性对照**：`curl -L https://TARGET/checkout/` 取 HTML，`grep -o '<client_id 前 12 字符>'`。
   PayPal JS SDK 必须拿到 client_id 才能渲染按钮，所以 SureCart 会把同一 client_id **内联进匿名可访问的结算页**。
   命中 ⇒ 该值等价公开配置，机密性影响≈0，只能按 low 记，且**不可利用**。
2) **secret 穷举**：对 `/processors` 加 `?context=edit`、`?_embed=1`、`?expand=processor_data`、`?fields=processor_data`、`?ids=x`、`?live_mode=false` 各取一次，
   `grep -ci 'client_secret|secret|sk_live|api_key'`。SureCart 该端点历史上**从不返回 secret**（secret 在 /settings 或 app.surecart.com 侧）。

## 写路径封堵确认（一次性做完，别反复试）
```
POST   /wp-json/surecart/v1/processors            -> 401 rest_forbidden
PUT/PATCH/DELETE /wp-json/surecart/v1/processors  -> 404（路由无这些方法）
DELETE /wp-json/surecart/v1/processors/{id}       -> 401
GET    /wp-json/surecart/v1/processors?_method=DELETE|POST   -> 401（_method 覆盖无效）
GET    /wp-json/surecart/v1/processors?_method=PATCH&id=x   -> 404
GET    /wp-json/surecart/v1/processors/{id}/payment_method_types -> 422 not supported
GET    /wp-json/surecart/v1/settings[?customer_ids=x|?ids=x|?live_mode=false] -> 401 ×3
```
写完回读 `GET /processors` 比对 `id/updated_at` 证明无副作用。

## 别浪费时间：白拿货路径不成立
- `POST /checkouts {email, line_items:[{price_id,quantity}]}` → 200 draft，`client_secret` 计数 0，`current_payment_intent=null`
- 带 `"processor_id":"<paypal uuid>"` 更新 checkout → 200，仍 draft，仍无 payment_intent
- `POST /checkouts/{id}/confirm` → 200 但 paid_amount=0 / order=null
- `POST /checkouts/{id}/finalize` → **403 `test_mode_restricted`「Test order successful, but not processed」**（live/mock 皆然）
- `POST /checkouts/{id}/manually_pay` → 401
- 回查 `/licenses?customer_ids=x` 确认无新 license

## 同站配套真问题（别漏）
同一 SureCart 4.0.1 上 `/wp-json/surecart/v1/{orders,checkouts,licenses,...}?customer_ids=<任意非空标量>` 才是 critical 越权（全量 PII + license key），见任务 #198 finding 1763。`/processors` 只是同一版本号旁的 low 级噪音。