# 礼卡站资金链路断点判定：收款地址 bech32 非法 + 无链上校验/回调

## 适用指纹 / 前置条件
- 纯静态 SPA 礼卡店，收款钱包写在前端 `assets/js/config.js`（`wallets.BTC` / `wallets.LTC` / `wallets.ETH` 等），`checkout.html` 下单时 `address` 直接取 `coins[0]`（默认 BTC）。
- 后端为 PHP 单文件 `api/orders.php`，无支付网关/回调后端。
- 无需账号，只要出网可达 + 公链 API 可达。有本地代理时用 `--noproxy '*'` 直连。
- 业务逻辑缺陷类（payment-address-invalid / missing on-chain verification），归 app-audit。

## 复现步骤（全部 curl，实测有效）

```bash
T=https://target157.example.com
ADDR=bc1q7x8m4v3k2p9s6d5f4g3h2j1k0l9m8n7p6q5r4s3 # 从 config.js 里取

# 1) 拿公开前端钱包配置（收款地址写死在前端）
curl -sk --noproxy '*' --max-time 25 "$T/assets/js/config.js" | grep -iE 'wallets|BTC|LTC|ETH|coins'

# 2) 判地址语法是否合法：多公链 API 交叉验证（任一报错即非法）
curl -s "https://target158.example.com/api/address/$ADDR" # 非法 → base58/bech32 error
curl -s "https://mempool.space/api/address/$ADDR" -o /dev/null -w '%{http_code}\n' # 非法 → 400
curl -s "https://target159.example.com/rawaddr/$ADDR" # 非法 → not-found-or-invalid-arg

# 3) 合法对照（必须返回 200，用来排除"API 挂了/网络问题"）
curl -s "https://mempool.space/api/address/bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq" -o /dev/null -w '%{http_code}\n'

# 4) ETH/LTC 同款地址查链上活动（是否从未使用）
curl -s "https://api.target160.example.com/v1/eth/main/addrs/<ETH_ADDR>/balance" # 看 total_received / n_tx

# 5) 探支付校验/回调面是否存在
for p in pay payment status verify webhook callback notify admin keys; do
 code=$(curl -sk --noproxy '*' -o /dev/null -w '%{http_code}' "$T/api/$p.php")
 echo "$p.php $code"
done
# 全 404 → 无链上校验/回调/支付状态接口
```

## 判据
- `config.js` 里 `wallets.BTC` / `wallets.LTC` 直接就是结算收款地址，且 `checkout` 默认 coin=BTC 用它下单 → 收款地址面确定。
- 三路公链 API 对该地址一致报错，而合法对照地址 200 → 地址 bech32/校验和语法非法，付款方无法构造合法转账。
- ETH 地址 blockcypher `total_received=0 / n_tx:0` → 只是合成占位串，从未产生过链上活动。
- `api/{pay,payment,status,webhook,callback,notify}.php` 全 404，且订单状态只能 admin `action=update` 改 → 无链上到账校验、无回调，到账不可自动判定/追踪。

## 失败/常见原因
- 只想看 HTTP 200 就当"地址有效" —— 公链 API 对非法地址可能回 200 带 error 字段，必须看 body / 用合法地址做对照。
- 只查一条链的 API，遇到该 API 抖动会误判 —— 至少两到三条交叉（blockstream + mempool + target159.example.com）。
- fake-ip 劫持导致拿回 SPA 外壳 —— 加 `--noproxy '*'` 或 `--resolve` 钉源站。
- 把"接口返回成功"当到账 —— 本类站根本没有校验接口，status 是人工改的，绝不能当资金到账证据。

## 资金面结论（重要）
本目标资金下发链路在**收款地址层即断裂**：默认 BTC/LTC 地址语法非法，付款方无法转账、资金无法到账；全站无链上校验、无回调、无支付状态接口。资金面如实记为「未成功」，卡点 = "收款地址非法 + 无链上到账校验闭环"，不写成打通、不写成到账。
