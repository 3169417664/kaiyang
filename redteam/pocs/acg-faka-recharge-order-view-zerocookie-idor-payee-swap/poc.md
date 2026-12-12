# acg-faka 充值单视图 /user/recharge/order.{tradeNo}.2 零 Cookie 越权读取他人充值单（token/收款地址/trade_id/pay_url）+ 串 BEpusdt 零签名改址

## 一句话结论
`/user/recharge/order.<18位tradeNo>.2` 这个「充值单视图」只按 `trade_no` 取数，不带 `user_id`/归属条件，也不要求登录；零 Cookie 即可拿到他人待支付充值单的 `token`、收款地址、`trade_id`、`order_id`、`payment_url`。拿到 `trade_id` 后可直接打下游 BEpusdt 的 `/api/v1/pay/update-order`（该组漏挂 SignVerify），零签名把收款网络改成平台已配置的其它链，收银台逐字节翻转。

## 前置条件
- 目标为 acg-faka（异次元发卡）3.8.x 系，带充值模块；下游收单为 BEpusdt（响应头 `payment-gateway: https://github.com/v03413/BEpusdt`）
- **零账号 / 零 Cookie / 零 Authorization**
- 一个他人的 18 位 `tradeNo`（不是秘密：支付回跳 URL、收银台地址、客服沟通、订单截图都含；CSPRNG 生成，不可枚举）
- 直连：`curl -sk --noproxy '*'`；该族站点可能按 TLS 指纹切 curl，必要时用 python requests + `SNIAdapter(server_hostname=域名, TCP 直连源站 IP)` + `trust_env=False`

## 复现步骤
### 1) 自建一笔充值单取基线
在自己的账号下建一笔待支付充值单，记下 `tradeNo` 与该单在浏览器里的收款页字段（`token`/`trade_id`/`payment_url`/`order_id`）。

### 2) 零 Cookie 读自己的单（证明视图可达）
```http
GET /user/recharge/order.<自己的tradeNo>.2 HTTP/1.1
Host: ai-buy.vip
```
（不带 Cookie、不带 Authorization）
期望：`200 / 1693B / text/html`，正文是 `Submit.html` 收银台表单，含 `token`、`trade_id`、`payment_url`、`order_id`、收款地址。

### 3) 换他人 tradeNo（主判据）
```http
GET /user/recharge/order.<他人tradeNo>.2 HTTP/1.1
Host: ai-buy.vip
```
期望：同样 `200 / 1693B`，返回的是**他人订单**的 `token`/`trade_id`/收款地址/`pay_url`；与步骤 2 字段结构一致，仅值不同。
判据：响应中存在 `<form ... Submit.html`、`token`、`trade_id`、`payment_url`/`order_id`，且这些值可直接用于收银台。

### 4) 负控（证明存在性分支真实执行）
- 同单换视图后缀 `.1`：`GET /user/recharge/order.<他人tradeNo>.1` → `200 / 34B / {"code":0,"msg":"视图不存在"}`
- 随机 18 位 tradeNo + `.2` → 同为 34B「视图不存在」档
说明 `.2` 是真实视图、`.1` 不是；34B 空档与 1693B 命中档完全不同，排除统一兜底页。

### 5) 串联：零签名改收款网络
从步骤 3 页面取 `trade_id`：
```http
POST /api/v1/pay/update-order HTTP/1.1
Host: pay.ai-buy.vip
Content-Type: application/json

{"trade_id":"<他人trade_id>","currency":"USDT","network":"tron"}
```
期望：`200 / 360B`，返回 success；再按步骤 3 回读 `/user/recharge/order.<tradeNo>.2`，`token` 变为平台 TRON 钱包地址、`trade_type` 翻转。
复原：同接口 `{"trade_id":"...","currency":"USDT","network":"bsc"}` → 切回原网络。

## 判据速查
| 观测 | 结论 |
|---|---|
| 零 Cookie `.2` 返回 1693B `Submit.html`，含 token/trade_id/payment_url | 充值单视图无鉴权、无归属校验（命中） |
| 同单 `.1` 返回 34B「视图不存在」 | 视图后缀真实分流，排除统一兜底页 |
| 他人单与自建单字段结构一致、值不同 | 不是缓存/自己的单 |
| `update-order` 200/360B 且回读 token 变平台钱包 | 零签名写面成立 |
| 只改 trade_id、不改其它参数 | 归属条件完全缺失 |

## 影响与边界
- **读面**：他人充值单的支付 token、收款地址、`trade_id`、`order_id`、`pay_url` 全部泄露；可用于冒充收银台、诱导付款、订单关联分析。
- **写面**：能把待付单的收款网络切到平台已配置的其它链（tron/bsc 等），使付款人付到平台另一钱包；**不能指定攻击者自己的地址**（只能选平台已配置钱包），**trade_no 为 CSPRNG 不可枚举**，**回调验签在位**（未验证伪造回调入账）。
- 商城页与收银台可能不同步（缓存/视图差异），以 `.2` 视图与 `update-order` 回读为准。

## 失败常见原因
1. **带 Cookie 测** → 走到用户中心分支，响应不同；主判据必须零 Cookie。
2. **用 `.1` 或省略后缀** → 34B「视图不存在」，误判「接口不存在」。
3. **tradeNo 截断/补零** → 空档；必须完整 18 位。
4. **走代理或 curl 被 TLS 指纹切** → `000`/TLS EOF；改用 python SNIAdapter 直连源站 IP。
5. **把「视图不存在」当权限拒绝** → 它是存在性分支，不是 403。

## 与既有条目的关系
- kb#28365 是同站 `/user/api/order/state` 的金额/状态读取（POST，凭 trade_no）；本条是 `/user/recharge/order.{tradeNo}.2` 的充值单视图，泄露支付 token/收款地址/pay_url，并串联下游改址，端点和影响不同。
- kb#29023 是 BEpusdt `/api/v1/pay/update-order` 零签名改址本身；本条补充「充值单视图先泄露 trade_id」的入口链。