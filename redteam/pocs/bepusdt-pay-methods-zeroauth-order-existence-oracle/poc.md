# BEpusdt `POST /api/v1/pay/methods` —— 免鉴权订单存在性 / 生命周期 oracle

## 结论（2026-11-12 实测，bepusdt.bei-bei.com）

`POST /api/v1/pay/methods` 与 `/api/v1/pay/update-order` 同属 `engine.Group("/api/v1/pay")` 裸 Group.POST，
未经 PostRegister/GetRegister ⇒ 不入 secureRoute（免 AdminSecure）与 authRoute（免 Authorization）。
但**部署层 nginx 的精确 deny 只覆盖 update-order，未覆盖 methods**：
update-order 恒 nginx 原生 403（归一化 154B `nginx/1.18.0 (Ubuntu)` 模板），
methods 则直接回 Go 应用层 JSON ⇒ 该端点应用层完全可达。

## 三档判据（串行 ≥3s，`curl -skS --noproxy '*'`，零 Cookie）

| 请求体 | HTTP | 长度 | 响应 | 含义 |
|---|---|---|---|---|
| `{"trade_id":"<已过期真实单>"}` | 400 | 45B | `{"message":"order expired","status_code":400}` | **单在库**，status=3 被过期分支短路 |
| `{"trade_id":"<格式合法随机值>"}` | 400 | 47B | `{"message":"order not found","status_code":400}` | 不在库（阴性对照，两次随机逐字节同 md5） |
| `{}` | 500 | 138B | `request error: Key: 'methodsReq.TradeID' ... required` | 直达 Gin handler，泄露 struct 名；请求体无任何签名字段 |

响应头一律带 `payment-gateway: https://github.com/v03413/BEpusdt`，不下发 Cookie。

## 源码真值（v1.23.6）

- `app/router/epusdt.go:25-30`：三条裸注册；`orderGrp.Use(epHdr.SignVerify)` 只挂 `/api/v1/order/*`。
- `app/handler/epusdt/epusdt.go` `GetPaymentMethods`：`model.GetTradeOrder(req.TradeID)` 后**唯一门槛**是
  `if order.Status == model.OrderStatusExpired → 400 order expired`（OrderStatusExpired=3）；
  不校验归属/会话/客户端指纹，也不校验 ExpiredAt 时间戳。
- `app/model/order.go:166` `GetTradeOrder`：`Db.Where("trade_id = ?", tradeId).Limit(1).Find(&order)`，单条件无商户维度。
- `methodsReq` 仅 `trade_id`(required) + `currency`(可选)。

## 重要纠错（历史条目不要再沿用）

`PaymentItem` 实际字段只有：
`amount / actual_amount / fiat / exchange_rate / currency / network / token_net_name / token_custom_name / is_popular`
—— **不含收款地址**。`model.GetAvailableAddress` 只在 `GetPaymentItem` 里用于 `count==0` 判通道可用性，
地址本身不回吐。收款地址只能从 `GET /pay/checkout-counter/{trade_id}` 的 SSR HTML（`id="walletAddress"`）取。
历史 BEpusdt 弹药条目里的「methods 回吐收款地址」说法需要按此修正。

## 前置与坑

1. 想拿 200 + methods 数组，必须用 **status != 3** 的 trade_id（未过期未付或已支付）；BEpusdt 默认单有效期仅 20 分钟，
   隔夜自建单必然 expired，会误判成「接口不回数据」。
2. `--noproxy '*'` 必加，该域流量不进平台代理录制。
3. trade_id 为 go-nanoid 18 位 base62（62^18≈2.1e32），不可枚举，只能凭已泄露 ID 逐条判定。
4. 同组的 `/api/v1/pay/notify` 同样免 SignVerify 注册，其 handler 是否验签前落库值得单独验证。

## 影响边界（如实）

只证「零鉴权可按 trade_id 查库并区分存在/已过期」；本接口不回吐金额以外的敏感字段（且过期单连 methods 都不回），
不构成批量导出；跨主体读取需另有他人 trade_id 样本才能坐实。