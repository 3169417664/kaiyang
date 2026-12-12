# 易支付 MD5 回调验签阴性判据（gptplus.fun / apengai.cn 实测，2026-11-11）

## 结论
免支付置已支付**不可行**。验签在双域均真实生效，属安全基线正面确认。

## 环境事实
| 域 | 商户 pid | notify 路径 | 备注 |
|---|---|---|---|
| gptplus.fun | 10339 | /api/payments/notify | /api/payments/xarr/notify = 404 |
| cdk.apengai.cn / apengai.cn | 10342 | /api/payments/notify | /api/payments/xarr/notify 存在，无签 400 fail |

网关：https://xarr.lfmf.cc/xpay/epay/submit.php，sign_type=MD5，与 http://*:3128 无关。
源码签名算法（server.js）：`md5( sort(k=v join &, 剔除 sign/sign_type/空值) + config.key )`，`safeEqual` 定长比较。

## 阴性矩阵（9 类变体，全部 400 "fail"）
1. 建单原始 sign + `trade_status=TRADE_SUCCESS` 精确重放 → 400
2. 空 sign → 400
3. 随机错签 `deadbeef*4` → 400
4. GET 方式全套参数 → 400
5. pid 改为另一域 10342 → 400
6. money 780.00 → 0.01 → 400
7. 跨订单：A 单签名 + B 单单号 → 400
8. 跨站：gptplus 签名投 apengai.cn → 400
9. 字段残缺（仅 pid / 仅 trade_status）→ 400

每次回查 `GET /api/orders/{no}/status` 均为 `pending_payment`，updatedAt 不变。
`/api/payments/return` 恒 303 → `payment-result.html?payment_error=verify`，不落状态。

## 交叉验证（服务端侧）
线上库 + WAL 回放后 `audit_logs`：
- payment.notify_rejected = 109
- payment.notified = 44
- payment.returned = 35
- payment.return_rejected = 16
本次探针订单对应记录：`{"orderNo":"GP261111D4B5FAE0C7468B86","reason":"signature_or_status"}`，与客户端收到的 400 一一对应。

## 判据
- 精确重放仍 400 ⇒ 签名覆盖了全部参与字段（不是「只验部分字段」）
- 跨订单/跨站重放 400 ⇒ 签名与 orderNo、商户号绑定
- 服务端审计有对应拒绝记录 ⇒ 不是前端/网关层拦截
三条同时成立即收口，不要继续猜密钥（22 候选 key × 全字段子集 × 4 拼接格式数千次比对零命中）。

## 附带：同批服务器权限面
2 跳路径穿越（`/assets/uploads/%2e%2e%2f%2e%2e%2f`）可达应用根：server.js / package.json / admin.html / payment-result.js / data/text-vault-auth.json = 200；
`.env`、`data/dev-secret.key`、`data/dev-admin-password.txt`、`data/payment-config.json` = 404；
3 跳及 %252e 双重编码 → nginx 400（天花板在应用根，取不到 /proc/self/environ、/etc/passwd）。
支付配置只由 `PAYMENT_CONFIG_B64` / `ALIPAY_PAYMENT_CONFIG_B64` 环境变量注入，库内无密钥字段。