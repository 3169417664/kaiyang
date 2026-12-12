# 订单建单成功但读路径整体断链（status 恒 506 / query 恒 524 / checkout 404）——阴性情报

## 一句话
建单接口返回 `order_id` + `order_access_token` + `checkout_token`，但三个读入口全部不可用：
- `POST /api/orders/status/` 用**建单直接返回**的 `order_id`+`order_access_token` → 恒 `{"code":506,"message":"未找到订单，请检查订单号或联系方式。"}`
- `POST /api/orders/query/` 用**建单原样提交**的 `contact_channel`+`contact_value`+`query_password` → 恒 `{"code":524,"message":"查询密码不正确，请检查邮箱和查询密码后重试。"}`
- `GET /payment/checkout/<token>/` → 404（`x-matched-path: /[locale]/[...notFound]`）

对照组：不存在的邮箱返回**完全相同**的 524，无任何差异化 ⇒ 读口径看不到刚写入的订单。
**结论：这条链路只证明「写库可达」，不构成任意订单读取，IDOR / 状态机 / 支付流转测试在此断头。**

## 前置条件
- 目标 443 可达，Cloudflare 前置；`curl --noproxy '*'` 直连（走代理 TLS 断连/响应改写 = 假阴性）。
- 零账号、零 Cookie、零 Authorization、零验证码。
- 一个在售 `sku`（从商品页/前端 bundle 取）与它的现价（分）。
- 合规：这是**写面**，每建一单都落真实库；单入口 ≤50 次，验证完即停。

## 复现步骤

### 0) 建单（建立可复测基准）
```bash
H=https://<TARGET>
curl -sS -k --noproxy '*' -A "$UA" -X POST "$H/api/orders/" \
  -H 'Content-Type: application/json' \
  -d '{"contact_channel":"email","contact_value":"<自选邮箱>","query_password":"<自选口令>","sku":"<在售SKU>","payment_type":"alipay","expected_price_cents":<现价分>}'
```
命中回包（HTTP 200）：
```json
{"code":0,"message":"成功","data":{
  "order_id":"25452088314522353682",
  "order_access_token":"<43位base64url>",
  "status":"AWAITING_PAYMENT","business_status":"AWAITING_PAYMENT",
  "payment":{"provider":"kyren","checkout_type":"redirect",
             "checkout_token":"https://<TARGET>/payment/checkout/<token>"}}}
```
**先把 `order_id` 与 `order_access_token` 原样抄下来**，后续两发都用它。

### 1) 状态读：必然 506
```bash
curl -sS -k --noproxy '*' -X POST "$H/api/orders/status/" \
  -H 'Content-Type: application/json' \
  -H "Origin: $H" -H "Referer: $H/zh/orders" \
  -d '{"order_id":"25452088314522353682","order_access_token":"<同一 token>"}'
# → HTTP 200 {"code":506,"message":"未找到订单，请检查订单号或联系方式。"}
```
1 秒内复测、10 分钟后复测结果一致（排除写入延迟/抖动）。

### 2) 凭据读：必然 524，且与不存在邮箱无差异
```bash
curl -sS -k --noproxy '*' -X POST "$H/api/orders/query/" \
  -H 'Content-Type: application/json' \
  -d '{"contact_channel":"email","contact_value":"<建单同一邮箱>","query_password":"<建单同一口令>","requested_at":1794423748}'
# → HTTP 200 {"code":524,"message":"查询密码不正确，请检查邮箱和查询密码后重试。"}

# 对照组（必须做，否则无法证明"无差异"）
curl ... -d '{"contact_channel":"email","contact_value":"nobody-xyz-9911@example.com","query_password":"Wrong1234"}'
# → 逐字相同 {"code":524,...}
```

### 3) 收银页：404
```bash
curl -sS -k --noproxy '*' -o /dev/null -w '%{http_code}\n' "$H/payment/checkout/<token>/"
# → 404，响应头 x-matched-path: /[locale]/[...notFound]（Next.js 兜底）
```

## 必做的排除矩阵（否则会把"参数没写对"误判成"接口坏"）
逐项换一次，观察错误码是否变化——**全部不变**才能定"断链"：

| 维度 | 变体 |
|---|---|
| 域名 | apex / www / api 子域 |
| 前缀 | `/` 与 `/zh` |
| 方法 | GET（应 405） / POST |
| 参数键 | `order_id`、`order_access_token`、`access_token`、`token`、`order_no`、`email` |
| 头部 | 带/不带 `Origin`、`Referer`、`Cookie` |
| 类型 | 字符串 order_id vs 数字型（数字型另回 513） |

判据：只要出现一个变体返回订单详情，就不是断链而是键名不匹配；若全 506/524/400，则写读口径确实不一致。

## 影响判定
- **确认的缺陷**：写库与读取口径不一致，订单生命周期（查看/支付/对账）不可用，属业务一致性缺陷（medium）。
- **不成立的宣称**：不能写成"读到他人订单"或"IDOR"——三个独立订单（三个不同邮箱）均复现同一现象，且不存在邮箱与真实建单邮箱响应逐字相同。
- **对后续测试的意义**：该站订单域**不要再投入 IDOR / 状态机 / 支付回跳测试**，入口已断；转向建单侧（鉴权、人机校验、价格/数量篡改）与支付商侧。

## 失败时的常见原因
1. 没加 `--noproxy '*'`：TLS 断连 / 响应被代理改写，返回 000/502，误判"接口不存在"。
2. 键名或类型写错（如把 `order_access_token` 写成 `access_token`）：返回 400/506，与真断链混淆——必须按下表逐一对照。
3. 价格与 SKU 不匹配：`expected_price_cents` 与服务端现价不一致会被拒，先重新取价。
4. 邮箱被黑名单：保留域（example.com 等）可能直接拦，换正常域名自建邮箱。
5. 只测一次就下结论：至少 3 个独立订单 + 对照组 + 长间隔复测，否则可能是单条记录写失败。
6. 把 HTTP 200 当成功：错误分支也是 200，判据必须落在 `code` 与 `data` 字段上。