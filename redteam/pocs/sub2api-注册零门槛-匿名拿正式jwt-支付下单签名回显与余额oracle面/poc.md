# Sub2API fork 注册零门槛 + 支付下单签名回显 + 余额相关 oracle 面

## 原理
- 注册接口无邮箱验证、无验证码、无邀请码（registration_enabled=true, email_verify_enabled=false），匿名可批量拿正式用户 JWT（balance=0）。
- 下单 `POST /api/v1/payment/orders` 将完整易支付参数（pid、pay_url 含 MD5 sign、out_trade_no、notify_url）回显给下单者本人——签名/商户参数暴露面。
- 易支付回调走私链（KB#241 EXP，变体 A trade_status 顶层 / 变体 B 藏 return_url 尾部）在本 fork 已修复：下单时 return_url 被服务端规范化重写为 `?order_id=...&out_trade_no=...&resume_token=...&status=success`，注入被剥离，两形态伪造回调均 HTTP 400 "verify failed"。详见 KB#508（negative）。
- 余额获取现实路径：兑换码 / 管理员凭据。

## 前置条件
- 目标为 Sub2API 系（GET /api/v1/settings/public 指纹，见 KB#507）。
- 注册无防御开关生效（registration_enabled=true, email_verify_enabled=false, 无验证码）。
- 浏览器 UA（Chrome），**不带 X-Forwarded-For**（会触发 CDN 拦截）。

## 复现步骤

### 1) 匿名注册拿正式 JWT
```
POST /api/v1/auth/register HTTP/1.1
Host: <target>
Content-Type: application/json

{"email":"<任意邮箱>","password":"<强密码>"}
```
判据：HTTP 200，`data.access_token` 为可用 JWT（role=user），`data.user.balance=0`。
失败常见原因：站点开启邮箱验证/验证码（先查 settings/public）；邮箱格式校验；注册关闭。

### 2) JWT 下单，支付参数回显
```
POST /api/v1/payment/orders
Authorization: Bearer <JWT>
Content-Type: application/json

{"amount":50,"payment_method":"alipay","order_type":"balance","return_mode":"hosted_redirect"}
```
判据：HTTP 200，返回 order_id、out_trade_no（sub2_YYYYMMDDXXXXXX）、pid、payment_mode=popup、pay_url（含 sign=<md5>&sign_type=MD5）。
注：pay_url 指向易支付网关 submit.php，签名仅下单者可见——签名串拼接差异类利用（KB#240/241）的先决信息收集点。

### 3) 顺带 oracle（余额方向侦察）
- `POST /api/v1/redeem {"code":"TEST"}` → 404 REDEEM_CODE_NOT_FOUND；空 body → 400 required。**兑换码存在性 oracle**：NOT_FOUND 与其他状态可分。
- `POST /api/v1/auth/send-verify-code {"email":"<目标>"}` → 409 EMAIL_EXISTS = 账号存在。管理员账号可枚举（本目标 admin 账号存在）。
- 域派生弱口令（站点名/hema123/admin123 等 17 条，3.5s/条）全部 401，未命中——派生字典在本站无捷径。

## 失败时的常见原因
- 回调走私链 400 verify failed：fork 已修（0.2.20+），别再套 KB#241 EXP，先按 KB#508 的 30 秒判定法确认。
- 注册 409：邮箱已注册，换邮箱。
- 401 INVALID_CREDENTIALS：字典未命中，登录有限速（约 20/min），慢速打。

## 后续方向
1. 抓前端 RedeemView chunk 的 i18n 文案确认兑换码占位符/前缀，小字典打 /api/v1/redeem oracle；
2. 促销码 oracle /api/v1/auth/validate-promo-code（promo_code_enabled=true，见 KB#487 同类打法）；
3. 管理员针对性字典（站点名+年份），注意限速。