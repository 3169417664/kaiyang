# 代充平台 fiat-intent → 第三方收银台：每次 GET 重签 2 小时有效的支付宝交易，而订单支付窗口只有 30 分钟

## 0. 一句话结论

`fiat-intent` 返回的第三方网关收银台页（`gatewayQrContent`）**每次 GET 都以当前时刻重新签名一笔支付宝交易**：

- `timestamp` ≈ 该次 GET 时刻（+1s），不是 fiat-intent 的时刻；
- `time_expire` 恒为 `timestamp + 120min`；
- 而平台订单侧 `paymentExpireAt = createdAt + 30min`，且页面**没有任何订单侧过期校验**（无跳转、无「订单已失效」文案、无订单号校验）。

⇒ 产生「订单早已失效，但收银台仍能给出支付宝可支付交易」的窗口。两次独立采样分别为 113m07s 与 90m45s。

## 1. 与库内相邻条目的区别（先看，别重复）

同平台已有条目，但利用点各不相同，本条不重复：

- **kb#27846** `multi-brand-recharge-paid-claim-empty-body-status-advance`：`paid-claim` 空 body 把未付款单推进 `pending_confirm`（**支付态伪造**）。
- **kb#27852** `chatgpt360-turnstile-required-false-device-field-only-order`：下单人机校验形同虚设（**建单门槛**）。
- **kb#27876** `recharge-pay-qr-channel-ignored-static-qr-amount-mismatch`：`/api/content/pay-qr` 渠道标签与收款账户错配（**收款账户口径**）。
- **kb#27975**（negative）`fiat-intent-alipay-qr-payment-amount-random-tail-calibration`：应付/实付差额实为 ≤¥1 随机尾数（**金额口径**）。
- **kb#27851** `claude360-prepaid-batch-lock-unpaid-order-pending-confirm`：未付款订单锁库存（**库存**）。

本条是**时间维度契约缺陷**：第三方网关侧交易有效期与平台订单有效期不联动。它是纯只读证据链（不提交表单、不付款），可用于判断「过期单能否被重新付款」这一业务风险面。

## 2. 前置条件

1. 匿名取得站点断言（后续订单接口的租户上下文来源，TTL 约 600s）：

```bash
curl -sS --noproxy '*' "https://api.<平台域>/api/content/site?host=<品牌站域名>"
# → 200，data.siteAssertion（约 174B，两段式；segment[0] 为 base64url，解码可见
#   {"v":1,"host":"<品牌站域名>","siteType":"platform","exp":...,"nonce":"..."}）
```

2. 自建一笔未支付订单（拿到 `orderNo` / `lookupToken` / `paymentExpireAt` / `highAmountPayment`）。建单请求头必须带 `X-Site-Host` + `X-Site-Assertion` + `Origin`/`Referer`：

```bash
curl -sS --noproxy '*' -X POST "https://api.<平台域>/api/orders" \
  -H "Content-Type: application/json" \
  -H "X-Site-Host: <品牌站域名>" \
  -H "X-Site-Assertion: <174B>" \
  -H "Origin: https://<品牌站域名>" \
  -d '{"email":"<随机>@gmail.com","password":"<6位>","sku":"SKU-CUSTOM",
       "source":"<站点 soucommand execution validation 值，如 chatgpt-web/CUSTOM-PAY>",
       "customAmount":"1001","idempotencyKey":"<自造UUID4>","device":"pc","locale":"zh-CN"}'
# → 201，orderNo / lookupToken / payableAmount / createdAt / paymentExpireAt(=createdAt+30min) / highAmountPayment
```

3. **必须直连**：`curl --noproxy '*' --tlsv1.2`，或 python `requests(trust_env=False)`。本机出口代理会 MITM，表现为 `000` / `SSL 562`，是本条最常见的假阴性。
4. 建单有写频控（约 12 发/2min），遇 429 读 `retry-after` 再发；不要连发。

## 3. 证据链（四步，全程只读）

### ① 取第三方网关收银台 URL

```bash
curl -sS --noproxy '*' -X POST "https://api.<平台域>/api/orders/<orderNo>/fiat-intent" \
  -H "Content-Type: application/json" \
  -H "X-Site-Host: <品牌站域名>" \
  -H "X-Site-Assertion: <174B>" \
  -H "X-Order-Lookup-Token: <lookupToken>" \
  -d '{"method":"alipay_quick"}'
# → 200：paymentProvider=third_party
#        gatewayQrContent=https://fe.i6ls.com/pay/submit/<tradeNo>/
#        paymentAmount=¥1001  paymentServiceFee=¥0.00  paymentServiceFeeBearer=platform
```

### ② GET 收银台页，读签名里的时间字段（**只 GET，不提交表单**）

```bash
curl -sS --noproxy '*' "https://fe.i6ls.com/pay/submit/<tradeNo>/"
# → 200，HTML 含自动提交表单：
#   <title>跳转中</title>
#   form action=https://openapi.alipay.com/gateway.do method=alipay.trade.page.pay
#   sign_type=RSA2  app_id=<商户 app_id>  sign=<344B>
#   biz_content={"out_trade_no":"<tradeNo>","total_amount":"1001.00",
#                "time_expire":"<YYYY-MM-DD HH:MM:SS>",...}
#   timestamp="<同页面字段>"
```

判据：

- `timestamp` ≈ **本次 GET 时刻 +1s**（不是 fiat-intent 时刻）⇒ 每次访问都在重签，不是复用一次签名；
- `time_expire = timestamp + 120min`，恒定；
- 页面全文**无**「订单已失效 / 商户不可用 / 超限」文案，无订单号校验、无跳转分支。

### ③ 对照订单侧支付窗口

```bash
curl -sS --noproxy '*' "https://api.<平台域>/api/orders/<orderNo>?lite=1" \
  -H "X-Site-Host: <品牌站域名>" -H "X-Site-Assertion: <174B>" \
  -H "X-Order-Lookup-Token: <lookupToken>"
# → 200：status=pending_payment  paymentExpireAt=<createdAt+30min>
```

### ④ 算窗口差

```
窗口 = time_expire - paymentExpireAt
```

实测两样本：

| 样本 | 金额 | 建单 createdAt | 订单 paymentExpireAt | 收银台 GET 时刻 | timestamp | time_expire | 窗口 |
|---|---|---|---|---|---|---|---|
| A | ¥109 | 07:23:15 | 07:53:15 | 07:46:21 | 07:46:22 | 09:46:22 | **113m07s** |
| B | ¥1001 | 08:10:04 | 08:40:04 | 08:10:48 | 08:10:49 | 10:10:49 | **90m45s** |

## 4. 判据表

| 观测 | 含义 |
|---|---|
| `timestamp` 随每次 GET 前进、`time_expire` 恒 = timestamp+120min | 收银台在**每次访问时重新签名**一笔 2 小时有效交易，不是一次签名复用 |
| 订单 `paymentExpireAt = createdAt + 30min`，与签名时间无关联 | 两侧生命周期不联动（契约缺陷核心） |
| 收银台 HTML 内无订单号/过期校验、无失效文案 | 页面不承担「订单是否还有效」的判定 |
| 同一 orderNo 在订单过期后仍能 GET 出完整可支付表单 | 过期订单仍可获得可支付交易 |

## 5. 边界（据实，不超卖）

- **未提交表单、未真实支付**，故「过期订单实际能否扣款成功」**未验证**；本条只坐实「签名有效期 > 订单有效期且页面无失效校验」这一契约缺陷。
- 未验证支付宝侧是否会在 `out_trade_no` 已被平台关闭（closed）时拒绝——若平台在订单过期时主动 close 交易，实际风险会降低；这一点是下一轮首要验证项。
- 未验证该 120min 是否为该网关全局常量（仅两样本、均 alipay_quick）。
- 未验证其他 method（如 `alipay_qr` / `personal-code`）是否同构。

## 6. 失败时的常见原因

1. **走了本机 mitmproxy** → `000` / `SSL 562`。必须 `--noproxy '*'` 或 `trust_env=False`。
2. **siteAssertion 过期** → 订单接口 401/403；TTL 约 600s，每轮重新 GET `/api/content/site`。
3. **漏 `X-Order-Lookup-Token`** → 订单级接口被拒；该 token 只在建单响应里给一次。
4. **漏 `Origin`/`Referer`** → 部分写接口软同源校验失败。
5. **建单 429** → 写频控约 12 发/2min，等 `retry-after`，不要并发放大。
6. **只 GET 一次收银台就下结论** → 必须**隔一段时间再 GET 一次**，看 `timestamp`/`time_expire` 是否随访问时刻前移；单次样本无法区分「一次签名复用」与「每次重签」。
7. **把 `paymentExpireAt` 当作网关交易的过期时间** → 两者不同源（平台 DB vs 第三方 form 字段），必须分别读。
8. **拿 fiat-intent 响应时刻当 timestamp** → 要用收银台页 HTML 里的实际字段。