# BEpusdt /api/v1/pay/update-order 利用边界与二次确认要点

## 成立的部分
- `app/router/epusdt.go`：`/api/v1/pay` 组（methods / update-order / notify）**无 Use(SignVerify)**；`SignVerify` 只挂在 `/api/v1/order` 组。
- 该组不走 `router.PostRegister`，因此不登记进 `secureRoute`/`authRoute`，`sessionAuth` 中间件直接放行。
- `UpdateOrder`（`app/handler/epusdt/epusdt.go:204`）体内**无 status 检查、无归属校验**，直接 `GetTradeOrder → RebuildOrder → Db.Save`。
- `RebuildOrder`（`app/model/trade.go:173`）在 `OrderId + TradeType + Money + Fiat` 全同时短路；`TradeType` 一变即 `BuildTrade` 重新分配 address/amount/rate/ExpiredAt 并落库。

## 关键限制（易被误判为"换成攻击者钱包"）
`UpdateOrder` 构造 `OrderParams` 时**不带 Address 字段**（只给 Money/OrderId/TradeType/RedirectUrl/NotifyUrl/Name/Timeout/Fiat），
而 `BuildTrade` 只在 `p.Address != ""` 时才采用入参地址，否则 `GetAvailableAddress(trade_type)` 从钱包表取。
⇒ 请求体里的 `address`、`money`、`status`、`order_id`、`address_locked`、`amount` 全部被忽略（实测回显 token 仍为平台原钱包地址）。
⇒ 攻击者只能在**平台已配置的钱包集合**内切换（实测 bsc / polygon / tron 三条链），不能把资金导向自有钱包。

## 过期单被接受
`/api/v1/pay/methods` 有 `if order.Status == OrderStatusExpired → 400 "order expired"`；
`UpdateOrder` **没有**对应判断 → status=3 的过期单也能改单，且 `CalcTradeExpiredAt(p.Timeout)` 会把 `ExpiredAt` 重算到未来（实测 expire 由过期变为 1087 秒），等于把付款计时器重新拉起。

## 判据速查
| 探针 | 预期回显 | 结论 |
|---|---|---|
| update-order 改 network | 200 `{"message":"success","status_code":200}` + trade_type/token 翻转 | 写面未授权成立 |
| 回读 checkout-counter | 长度 5563B→5269B，data-network/walletAddress 翻转 | 已落库 |
| 请求带 address=攻击者地址 | 回显 token 仍为平台地址 | 不能指定攻击者钱包（边界） |
| 过期单投 update-order | 200 success + expire 变正数 | 过期单复活 |
| 同组 methods 打过期单 | 400 `{"message":"order expired"}` | 对照组，证明 update-order 漏了状态门 |
| POST /submit.php 空 token 签名 | 12B `"签名错误"` | 易支付写面签名门有效（阴性） |
| 不存在 trade_id | 400/47B `{"message":"order not found"}` | 存在性 oracle |

## 通道注意
该族站点按 TLS 指纹切断 curl，用 `python3 requests` + 自定义 SNIAdapter(`server_hostname=<域名>`，TCP 直连源站 IP) + `trust_env=False`；串行 ≥5s，写面少发。