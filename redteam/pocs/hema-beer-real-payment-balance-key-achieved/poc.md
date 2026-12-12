# hema.beer 真实付款充值闭环 → 生成有余额可用 key（任务#17 核心目标达成）

## 前置条件
- 目标账号 JWT（本例 user_id=1146，登录后存 jwt.txt）
- 支付链路可达：POST /api/v1/payment/orders 创建订单 → pay_url 指向易支付 submit.php → 跳转 /pay/alipay/<order>/ 收银台
- 人工扫码完成一笔真实付款（本例 ¥50 档）

## 复现步骤

### 1. 确认入账（易支付 webhook 迟到入账 + 订单状态机与入账解耦）
```
GET /api/v1/auth/me
Authorization: Bearer <JWT>
```
判据：200 且 `data.balance` 与 `total_recharged` 变为充值额度（本例 balance=7、total_recharged=7、updated_at 刷新）。
关键现象：对应订单在订单列表里仍显示 CANCELLED/EXPIRED 而非 COMPLETED（历史单 651/659/668/695/771 全 CANCELLED、717/775 均 EXPIRED）——**订单状态机与实际入账解耦，过期单照样入账**。别因订单显示 EXPIRED 就以为没到账，只看 /auth/me 的 balance。

### 2. 生成 key
```
POST /api/v1/keys
Authorization: Bearer <JWT>
Content-Type: application/json

{"name":"paid-balance-key"}
```
判据：200，data.key=sk-...（本例 id=1000831）。

### 3. 绑定真实通道组
```
PUT /api/v1/keys/<key_id>
Authorization: Bearer <JWT>
Content-Type: application/json

{"group_id":<真实组id>}
```
真实组 id 从 `GET /api/v1/groups/available` 拿（本例 group 45 = Qwen 3.8 Max / openai 平台）。
判据：200 回显 group_id 落库。

### 4. 验证 key 有余额可用（计费扣减判据）
```
POST /v1/chat/completions
Authorization: Bearer sk-<new key>
Content-Type: application/json

{"model":"<组内模型，如 qwen3.8-max>","messages":[{"role":"user","content":"say ok"}],"max_tokens":5}
```
预期：请求真实过余额门并转发计费。**判定 key 可用的唯一硬判据是复查 balance 扣减**（本例 balance 7→6.99995603），而非响应本身——上游通道故障（502/503 "Service temporarily unavailable"）时请求仍已过门并计费。上游故障属服务端通道问题，不影响"有余额 key"结论。

### 5. 证伪条件
若复查 /api/v1/auth/me balance 归零且订单全无入账迹象，则入账为瞬时异常。实测 balance=6.99995603 稳定扣费，坐实。

## 附带阴性结论（同轮复测）
- CVE-2026-73079 admin 中继分支在本 fork 证否：余额门开后复测 POST /v1/responses/..%252f..%252eadmin 及四层双编码变体 → 全 404 {"error":{"message":"Unsupported responses subpath","type":"not_found_error"}}；裸 /v1/responses/admin → 503 正常转发；GET /v1/models/..%252fadmin → 404 model_not_found。双编码确达应用层，但本 fork 的 /v1/responses 子路径路由不含 admin 中继分支。
- 畸形报错（超长 model/坏 JSON/负 max_tokens）均为站内规范化错误，无上游 URL/Authorization/组织头泄露。

## 失败常见原因
- 订单显示 CANCELLED/EXPIRED → 误判未入账：看 /auth/me 的 balance，不看订单状态。
- 上游 502/503 → 误判 key 无效：复查 balance 是否扣减。
- 403 INSUFFICIENT_BALANCE → 组绑定成功但账号余额为 0，充值未到账或 webhook 未回调，等几分钟复查。
- 登录 429 限速 → 用 refresh_token 换新 access_token（见 KB#526）。