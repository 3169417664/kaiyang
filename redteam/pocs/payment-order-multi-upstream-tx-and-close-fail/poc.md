# 支付订单「一单多笔上游可支付交易 + 过期单上游关单失败」

## 前置条件
1. **一笔自建的真实订单** `(orderNo, lookupCode)`：
   - `POST /api/payments/preflight`，需一次真实 Turnstile token（自建 widget 取法见 `cloudflare-turnstile-自建-widget-绕过-公开-sitekey-turnstile.ren`；幂等键三元组见 `my-gpt-preflight-idempotency-hit-skips-turnstile-siteverify`）
   - 或 `/api/sms/orders`（sms-onetime 档，1000 分即可）
2. 信道：`python3 urllib`（`ssl` 校验关闭 + `trust_env=False` 清空代理）或 `curl --noproxy '*'`。该站经平台 mitm 代理恒 `CONNECT 502`，走代理必假阴性
3. 串行 ≥1.2s；全程**零付款、不扫码、不请求 fe.i6ls.com 或任何第三方**，二维码 URL 只作字符串记录
4. 建单详情（用于第 3 步回读对照）要留档：`updatedAt`、`status`、`events`

## 1) 核心判据 A：同一订单并存多笔上游可支付交易

```bash
# 渠道 1
curl -sS --noproxy '*' -X POST "https://<host>/api/payments/<orderNo>/prepare" \
  -H 'Content-Type: application/json' -H "Origin: https://<host>" \
  --data '{"paymentMethod":"ALIPAY","lookupCode":"<code>","termsAccepted":true}' \
  -w '\n[%{http_code} %{size_download}B %{time_total}s]\n'
# → 200 / 196B
# {"payment":{"provider":"I6LS","paymentMethod":"ALIPAY","state":"WAITING",
#  "outTradeNo":"<orderNo>A","payType":"jump",
#  "qrCodePayload":"https://<pay-domain>/pay/submit/<seq1>/"}}

# 同请求连发 3 次 → 200/196B，md5 逐字节相同、outTradeNo 恒 <orderNo>A  ⇒ 单渠道幂等

# 渠道 2
curl -sS --noproxy '*' -X POST "https://<host>/api/payments/<orderNo>/prepare" \
  -H 'Content-Type: application/json' -H "Origin: https://<host>" \
  --data '{"paymentMethod":"WXPAY","lookupCode":"<code>","termsAccepted":true}'
# → 200 / 196B / 新 md5
# {"payment":{...,"paymentMethod":"WXPAY","state":"WAITING",
#  "outTradeNo":"<orderNo>W","payType":"qrcode",
#  "qrCodePayload":"https://<pay-domain>/pay/jspay/<seq2>/"}}

# 回切 ALIPAY → md5 回到第一次的值，outTradeNo 与上游序列号全部复用
```

判据：
| 观察 | 结论 |
|---|---|
| distinct `outTradeNo` = 2（`…A` / `…W`） | 同一订单并存两笔上游交易 |
| distinct `qrCodePayload` = 2，且各带**独立上游序列号** | 两笔都是独立可支付交易，不是同一笔的别名 |
| 同渠道重发 md5 不变、回切复用旧值 | 幂等粒度=渠道；上限=渠道枚举数（本例 2），**不是无限累积** |
| 跨金额档（1000 分 / 85900 分）响应字节数、字段集、桶结构零差异 | 无金额上限闸门（限额轴阴性） |

## 2) 核心判据 B：过期单的上游关单失败

```bash
curl -sS --noproxy '*' -X POST "https://<host>/api/payments/<orderNo>/restart-check" \
  -H 'Content-Type: application/json' -H "Origin: https://<host>" \
  --data '{"lookupCode":"<code>","allowClose":true,"orderNo":"<orderNo>"}' \
  -w '\n[%{http_code} %{size_download}B %{time_total}s]\n'
```

三档全测（缺一会误判）：

| 场景 | body | 实测响应 |
|---|---|---|
| 未过期 + `allowClose=true` | — | 200 / **115B** / ~1.2–1.5s / `state=UNAVAILABLE`（短路，不出网） |
| 已过期 + 无上游交易 + `allowClose=false` | — | 200 / 115B / ~1.4s / `state=UNAVAILABLE` |
| 已过期 + **有**上游交易 + `allowClose=false` | — | 200 / **139B** / **~4.6s** / `state=CHECKING` |
| 已过期 + **有**上游交易 + `allowClose=true` | — | 200 / **201B** / **~7.8s** / `state=REQUIRES_SUPPORT` |

`REQUIRES_SUPPORT` 原文：
> 旧交易未能全部确认关闭，可能是支付通道不支持关单。请勿使用旧二维码或重复付款，请联系客服核对。

判据：`allowClose` 三档的**字节数 / 耗时 / state 三重分叉**证明它是真实上游调用而非装饰参数；`REQUIRES_SUPPORT` 即平台自述**上游关单失败**。

## 3) 零写入佐证（必做，把「交易存在」和「状态落库」切开）

```bash
curl -sS --noproxy '*' -X POST "https://<host>/api/orders/lookup" \
  -H 'Content-Type: application/json' -H "Origin: https://<host>" \
  --data '{"orderNo":"<orderNo>","lookupCode":"<code>"}'
```

期望（实测）：
```
status=AWAITING_PAYMENT / updatedAt 与建单时逐字符相同 / paidAt=null / cardCode=null
events=[{"type":"DETAILS_RECEIVED"}, {"type":"SMS_ORDER_CREATED"}]   ← 无 CLOSED / CANCELLED
过期单：status=EXPIRED / events=[SMS_ORDER_CREATED, ORDER_EXPIRED]
```
⇒ prepare ×N、restart-check ×N 全程未落地任何关单事件：**多笔上游交易存在于本地状态机之外**，平台既不关门也不记账。

## 4) 结论与授权边界（写作时必须保留）
- **成立**：同一订单并存多笔上游可支付交易；过期后上游关单失败 → 重复支付与资金错配面
- **未验证**：实际可支付性、是否真能重复入账、到账结果——均在授权边界外，**不得写成「已实现重复支付」或「已造成资金损失」**
- **后续（需新授权）**：向旧二维码实付一笔后观察 `reconcile` 是否重复入账；同一订单跨渠道各付一次；观察 `restart-check` 在部分已付时是否仍返回关单失败

## 5) 失败 / 误判的常见原因
- 用**伪单**打 `prepare` / `restart-check` → `404 ORDER_NOT_FOUND`，什么都测不到；必须自建真实单
- 只测**未过期**单 → 恒 `115B / ~1.2s / UNAVAILABLE`，会误判成「无缺陷」
- 只比 HTTP 状态码 → 三档全是 200；必须 `size + time_total + state` 三重判据
- 对 HTML 页面用 md5 比较会被 CF 注入的 `window.__CF$cv$params`/ray 打乱；本接口是纯 JSON 且无注入，md5 可用（但换实例时先验证一次稳定性）
- 走 mitm 代理 → `CONNECT 502` 全阴性
- 请求缺 `Origin: https://<host>` 可能被前置层拦（本实例 JSON 接口实测需要）

## 6) 证伪条件
同一 `orderNo` 下 distinct `outTradeNo` 恒为 1；或过期单上 `allowClose=true` 与 `false` 返回**同一 md5 / 同一耗时 / 同一 state**；或回读出现 `CLOSED`/`CANCELLED` 事件 → 本结论不成立。

## 7) 关联
- `my-gpt-preflight-idempotency-hit-skips-turnstile-siteverify`（如何零成本拿 lookupCode 建单）
- `my-gpt-restart-check-resubmit-order-existence-oracle`（同端点零鉴权订单号 oracle，403/114B vs 404/88B）
- `i6ls-聚合支付回调-notify-成功态验签实证...`（同链路回调验签阴性情报：匿名侧不可伪造支付成功）