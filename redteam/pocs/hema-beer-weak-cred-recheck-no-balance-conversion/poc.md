# 弱凭据命中账号的实际利用复核（负面收口）

## 前置条件
- 弱凭据命中：admin@<domain> / Admin@123（user_id=332，role=user，2026-10-30 注册，前人 IDOR 测试残留）
- 存量 JWT（登录态仍有效，作为普通用户通道）

## 复现步骤
1. `GET /api/v1/auth/me`（Bearer <JWT>）
   - 期望（判据）：200，`role=user, balance=0, frozen_balance=0, total_recharged=0, status=active`
   - 实测：与发现时完全一致——无入账、无权限边界提升
2. `GET /api/v1/keys`（Bearer <JWT>）
   - 期望：列出名下 key
   - 实测：4 把 key（1000723/1000337/1000325/1000323），quota=0 或自设值，均无余额
3. 取 quota=55 的 key 实调 `POST /v1/chat/completions`
   ```
   Authorization: Bearer sk-<key>
   Content-Type: application/json

   {"model":"gpt-4o-mini","messages":[{"role":"user","content":"hi"}]}
   ```
   - 期望：403 `{"code":"INSUFFICIENT_BALANCE","message":"Insufficient account balance"}`
   - 证明：key 级 quota 只是用量上限，消费扣账号 balance，余额中间件在转发前拦截（与 #1938/#1952 一致）

## 为什么无利用面（证否链汇总）
- `/api/v1/admin/*` 全 403（role=user）
- 支付回调伪造（验签含 trade_status）、易支付验签绕过三变体（全 400）、注册/资料更新塞 balance/role 字段（全剥离）、返利转移（aff_quota=0，需真实付费邀请）、兑换码（HEXA+16^12 空间+账号级 30 次 429 限速）、组切换计费绕过、订阅/试用/免费额度面（全空）均已证否
- key 级 quota/rate_limit 客户端可控但均不绕余额门

## 唯一现实路径
真实付款充值（¥50≈7 余额），支付链路已打通并存档 paylink.md；付款后 balance>0，`POST /api/v1/keys` 生成有余额 key。

## 证伪条件
账号 balance>0、任一 admin API 返回 200、或任一 key 在 balance=0 时返回 200 completion → 结论不成立。实测均阴。

## 失败时的常见原因
- JWT 过期：重新 POST /api/v1/auth/login 获取
- 误把 key quota 当余额：quota 是用量上限，计费走账号 balance