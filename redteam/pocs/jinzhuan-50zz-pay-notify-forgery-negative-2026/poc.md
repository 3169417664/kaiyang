## 前提
- 自建账号 + 自建活单（POST /api/pay/orders {method:alipay,packId:buyback-stage-1,qty:1} → outTradeNo）
- 每发后重读 GET /api/pay/orders/{outTradeNo} 与 /api/funds 做前后对照

## 必测维度（缺一不可）
1. 算法：HMAC-SHA256 / HMAC-SHA1 / MD5(无key) / MD5(raw+key) / HMAC 大写hex
2. key 集合：空、产品名、产品名+年份、通道商域名、纯年份、providerName（来自 /api/pay/channels）
3. 参数拼接顺序：按名升序 / 声明序 / 网关固定序 / 原始 JSON 序列化体
4. 载体：application/json、form-urlencoded、application/xml、multipart/form-data、text/plain（含 charset 变体）
5. 字段名：money / total_fee / amount / price；out_trade_no 的 16 种同义键
6. trade_status：TRADE_SUCCESS / SUCCESS / WAIT_BUYER_PAY / CLOSED
7. 旁路参数：skipSign、noverify、debug、sign=""、sign=null、JSON 重复 sign 键、sign 仅置 query
8. 重放：带 timestamp/nonce 同体连发 ≥5 次
9. 会话依赖：带有效 Bearer 再打一次（判断路由是否解耦鉴权）
10. 方法/路由：OPTIONS 取 Allow；HEAD/PATCH/DELETE；带尾斜杠

## 本例结论（阴性）
全部 224 发同一桶 400/4B "fail"；活单 state 恒 1；12 个资金桶 diff 全空。
三臂延迟 589.0 / 588.5 / 589.0 ms（σ 54~62ms）⇒ 验签前置于订单查询。
边界：未取得真实商户 key 时只能证明「匿名侧不可伪造」，不能声称验签实现无缺陷（先验签后查单使订单不存在/金额不符/重复通知等业务分支全部不可达）。