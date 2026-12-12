# AI Boxy 建单落库正样本 → 收银台商户凭证还原

## 0. 前置
- 443 可达；curl 用平台代理出口（本机 202.58.74.50）可通，直连亦通但易 301/抖动。
- 零账号 / 零 Cookie / 零 Authorization。
- Chrome131 UA；串行 ≥2s。

## 1. 唯一有效的建单契约（缺一项就会「成功但查不到」）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
MS=$(python3 -c 'import time;print(int(time.time()*1000))')
UUID=$(python3 -c 'import uuid;print(uuid.uuid4())')
curl -sS -k -A "$UA" -X POST 'https://www.ai2boxy.com/api/orders/' \
  -H 'Content-Type: application/json' -H 'Origin: https://www.ai2boxy.com' \
  --data "{\"contact_channel\":\"email\",\"contact_value\":\"<自控邮箱>\",\"query_password\":\"<自选口令>\",\"sku\":\"chatgpt-plus-monthly\",\"payment_type\":\"alipay\",\"expected_price_cents\":14500,\"turnstile_token\":\"\",\"idempotency_key\":\"$UUID\",\"client_param\":\"purchase:chatgpt-plus-monthly:zh:$MS\"}"
```
判据：200 / 约 896B / code:0，data.order_id 20 位、order_access_token 43 位、risk.captcha_verified=false、captcha_mode=disabled。

**关键差异**：缺 `idempotency_key` 与 `turnstile_token:""` 的简版 body 同样 200/code:0，但随后 status 恒 200/79B code:506「未找到订单」——属假成功，勿据此判定「建单不落库」。另：client_param 时间戳必须是 13 位毫秒，10 位秒或 19 位拼接值同样回 200/code:0 但订单从不落库（静默丢单，status 恒 code:506）。

## 2. 立刻回读（验证真实落库）
```bash
curl -sS -k -A "$UA" -X POST 'https://www.ai2boxy.com/api/orders/status/' \
  -H 'Content-Type: application/json' -H 'Origin: https://www.ai2boxy.com' \
  --data "{\"order_id\":\"<order_id>\",\"order_access_token\":\"<token>\",\"requested_at\":$(date +%s)}"
```
判据：200 / 732B / code:0，paid_at=null，payment.checkout_token=`https://payment.kyren.io/epay/redirect/order_<22位>`（真实第三方域，非 ai2boxy.com/payment/checkout/*）。

## 3. 收银台取证（商户凭证/通道/对账面）
```bash
curl -sS -k -A "$UA" 'https://payment.kyren.io/epay/redirect/<order_id>/' -o kyren.html
curl -sS -k -A "$UA" 'https://payment.kyren.io/epay/status/<order_id>'      # → {"status":"PENDING","returnUrl":"https://www.ai2boxy.com/zh/purchase/activate/"}
curl -sS -k -A "$UA" 'https://payment.kyren.io/epay/status/order_AAAAAAAAAAAAAAAAAAAAAA'  # → {"status":"NOT_FOUND"}（存在性 oracle）
curl -sS -k -A "$UA" 'https://payment.kyren.io/epay/return/<order_id>'      # → 200 轮询页；不存在单 → 404 {"code":40401,"message":"Order not found"}
```
收银台 200/10868B，title=Scan to Pay，商户 Pentry，Order amount 145.00 CNY，Total due 145.00 CNY；内联 `payInfoStr` 明文：
`payment_inst=ALIPAYCN / action=https://api-sea-global.alipayplus.com/gateway.do / partner=2088531875065060 / secondary_merchant_id=888000000015588084 / secondary_merchant_name=啟潤科技有限公司 / secondary_merchant_industry=7273 / product_code=NEW_WAP_OVERSEAS_SELLER / qr_pay_mode=4 / out_trade_no=2026111269534857 / total_fee=169.46 / currency=HKD / sign_type=MD5 / sign=7f1bb8eea6aabce5d955986e310e3fab / notify_url=https://oats.allinpay.com/notify/notify/alipayNotify / return_url=https://payment.kyren.io/epay/return/<order_id> / order_valid_time=1800`

三个 `<order_id>` 处同一值（形如 `order_eNuNW9jpyNlrVG8wedVK`）；收银台 URL 可换页不换参，`/epay/redirect/` 与 `/epay/status/` 用同一 token。

## 4. 第二独立收单实体（allinpay 直连通道）
同一建单接口换 `payment_type` 即得另一套收单主体，与 kyren/啟潤科技有限公司 **不同实体**：
- `payment_type=wxpay` → checkout_token=`https://oats.allinpay.com/payh5/pay/branchIndex?orderNo=2026111269536348`（网页收银台，orderNo 即通联外单号）
- `payment_type=paynow` → 返回 EMVCo PayNow QR 串，逐 tag 解出：
  `26-00=SG.PAYNOW / 26-02=201731166R728 / 59=ALLINPAY MERCHANT SERVICE / 54=27.83 / 58=SG / 62-01=2026111269536878`
  ⇒ 商户 UEN `201731166R728`、收单主体 `ALLINPAY MERCHANT SERVICE`
判据：QR/URL 内出现 `oats.allinpay.com` 或 `SG.PAYNOW` + `26-02` 段即命中；同一站点实测至少 2 个独立收单实体，说明对账/凭证面需按通道分别取证，别只取一条通道就下结论。

## 5. 前端静态产物侧扫描判阴（界定泄露点不在前端 chunk）
对站点 284 份 .js/.html 跑 B~F 五组正则，结论：前端 0 条真实密钥，真值全在支付跳转面。
- B（secret/salt/sign_key/apiKey/accessKey/appSecret/token）11 条 → 全为 i18n 文案与演示值（`demo-pro20x-access-token`/`demo-access-token`/`demo-auto-recharge-access-token`/`pi_preview_secret_not_real`），按 `demo|preview|not_real` 规则判 false。
- C（password/passwd/pwd）1 条 → "Show password" UI 文案。
- D（10./172.16-31./192.168.、*.workers.dev、*.pages.dev、trycloudflare、cfargotunnel、tunnel_id、account_id、zone_id）精扫 1 条 → SVG `<path d="...">` 里的 `10.105.318.85` 实为 `10.105` 与 `.318.85` 两段坐标小数连写，**不是内网 IP**；account_id/zone_id/tunnel_id 赋值 0 条。
- E（s3./oss-/r2.dev/upyun/qiniu/cos.ap-、AKIA/ASIA、sk_/pk_/rk_/whsec_、`-----BEGIN PRIVATE KEY-----`、mysql/postgres/mongodb/redis/amqp 连接串）全 0 条。
- F（支付商标 allinpay|kyren|stripe|cardnest|dd168ai）104 条 → 全为 UI 文案/字典键/域名白名单；F 邻近高熵串 34 条逐条核对全为 **Next.js CSP nonce**（形如 `nonce="5lSK+PeHMxishwGX3dPrAQ=="`，每文件仅 1 个且只出现在 `<script nonce=>`），非密钥。
- **阳性对照必做**：自建 positive_control.js 被同一套正则命中 E=6 / AKIA=1 / sk_live+whsec_=2 / 私钥=1，才证明扫描器本身有效。没有阳性对照的「全 0 命中」不能作为判阴证据。

## 6. 边界（避免过度宣称）
- 真实付款到账/下发未验证；不构成资金已得手。本维度定级 medium：拿到 partner/二级商户号/MD5 签名类型/回调地址，但**未取得签名 salt/私钥**，无法自行构造合法签名报文。
- www 侧订单子资源全 404（x-matched-path=/[locale]/[...notFound]）：`/api/orders/{id}/`、`/deliveries/`、`/deliveries/reveal/`、`/payment/`、`/invoice/`、`/paid-claim/`、`/resume/`。
- `/api/orders/recharge/resume/` 对新单/假单同回 200/91B code:524（按 contact+query_password 解析，不认 order_id）。
- 共享后端旁证：`GET https://api.ailighthousehub.com/api/content/site` 仅带 `X-Site-Host: www.ai2boxy.com`（零 Cookie/零断言）→ 200/84108B、53 SKU 全目录含价格与 commissionAmount；`/api/order-security/config` → `{"action":"order_create","ready":true,"required":false,"siteKey":""}`，人机校验服务端未启用。

## 7. 修复方向
- 建单强制校验 turnstile 结果（captcha_verified=false 直接拒绝），不要只在响应里记录。
- 幂等键与联系方式必须服务端强制，拒绝缺失幂等键的写入。
- 收银台页面不得内联完整支付参数（partner/二级商户号/签名/回调地址），改为服务端持有、签名后重定向。
- 第三方 `/epay/status|return/{order}` 增加签名/一次性票据，避免订单存在性与支付状态被任意枚举；`notify` 回调做验签 + 来源 IP 双校验。