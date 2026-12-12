# 会员建单回显上游易支付签名参数 —— 利用与收口口径（upgptplus.com 实测）

## 一、命中的现象（可直接复现）

`POST /api/recharge/public/payments`（会员会话 + `Origin` + 结构合法 `access_token` + 干净库存档）返回 `201`：

```json
{"success":true,"payment":{"payment_no":"PAY202611134266EB9827E05F","product_code":"PRO_5X",
 "provider_code":"epay","payment_method":"alipay","amount":720,"status":"pending",
 "fulfillment_status":"waiting_payment",
 "checkout_url":"https://xarr.lfmf.cc/xpay/epay/submit.php?pid=10303&type=alipay&out_trade_no=PAY202611134266EB9827E05F&notify_url=https%3A%2F%2Fupgptplus.com%2Fapi%2Frecharge%2Fpublic%2Fpayment%2Fcallback%2Fepay&return_url=https%3A%2F%2Fupgptplus.com%2F%3Fpayment_no%3DPAY202611134266EB9827E05F%23orders&name=5x+Pro+%E4%BC%9A%E5%91%98&money=720.00&sign_type=MD5&sign=6afbef3008d1ad47ec876db11ce37141"}}
```

外泄项：上游商户号 `pid=10303`、异步回调 `notify_url`、同步回跳 `return_url`、`sign_type=MD5`、**每笔订单的真实 `sign`**。

## 二、建单前置链（少走弯路）

| 层 | 校验 | 未满足时 |
|---|---|---|
| 1 | `Origin: https://<站点>` | 403 `origin_denied` |
| 2 | `access_token` 结构（`user.email` + `accessToken` + `sessionToken` + `expires`） | 400 `authorization_too_short` |
| 3 | 同档 pending 单去重 | 命中则**复用旧单**（`payment_no` 不变，`provider_code`/`payment_method` 不被消费）★实验设计陷阱 |
| 4 | 上游卡密库存预检 | 409 `payment_preflight_failed` |
| 5 | `provider_code` 白名单 | 409 `payment_provider_unavailable` |
| 6 | `payment_method` 白名单（按 provider 的 methods） | 400 `payment_method_invalid` |
| 7 | 频控固定窗口 ≈3 分钟 | 429 `rate_limited` |

做头对照/参数对照前，**先查库存窗口**：`GET /api/recharge/public/payment-options?plan_code=X` 看 `inventory_available>0` 且 `online_payment_available=true`，否则一定落在 409/400/429，拿不到 `checkout_url`，会得出「没测到」的假结论。

## 三、Host 头污染判定（结论：阴性）

| 组 | 头 | 结果 |
|---|---|---|
| A 基线 | `Host: <站点>` | 201，`notify_url=https://<站点>/api/...` |
| B 污染 | `+ X-Forwarded-Host: zzprobe.example` `+ X-Forwarded-Proto: http` | 201，**同一 payment_no、同一 sign**，两个 url 逐字节相同 |
| T1 | `+ X-Forwarded-Host: zzprobe.example`（另一档） | 201，`notify_url` 仍为站点固定地址 |

⇒ `notify_url`/`return_url` 由服务端固定拼装（取配置基址），**不可被头污染劫持**；想靠「把回调引到自己域名」截获上游回调这条路不成立。

## 四、sign 可推性判定（结论：不可推）

- 样本 ≥4 条真实 `(参数集, sign)`；多份样本必须**同时命中**才算成立（单条命中是巧合）。
- 枚举：字段序 7 种（易支付文档标准序 `pid,type,out_trade_no,notify_url,return_url,name,money` 与 `ksort` 序）× 编码 3 种（raw / `quote` / `quote_plus`）× 含/不含 `sign_type` × `money` 3 形态 × `name` 2 形态 × 拼接 4 种（`S+key` / `key+S` / `S&key=` / `S&key=&`）× 站点特有密钥 ≤50（品牌名、域名、pid、年份、`epay`、上游网关名、默认 demo 口令）。
- 本目标实测：`6720 + 1696 = 8416` 次 MD5 比对 **0 命中** ⇒ 验签覆盖全部参与字段、与订单号/商户号绑定、密钥不可从响应反推。
- 叠加回调侧实测（原参数精确重放 / 空签 / 错签 / `sign_type` 篡改 / `trade_status` 注入）全部 `400 "fail"`、订单状态不变 ⇒ **伪造回调置 paid 不成立**，不必再猜密钥。

## 五、定级口径

外泄的是「商户号 + 回调地址 + 每单真实签名」，属于支付协议素材外泄，为撞库/协议逆向/跨站比对提供输入；但本目标已证明无法由此转为支付状态篡改或资金损失 ⇒ medium，**利用链止于参数回显**，不要再往下硬打。