# GMPay v2.0.0 /pay/submit-tx-hash 真实待支付单实测（防重复踩坑）

> 补齐 KB 弹药 gmpay-epusdt-cashier-write-endpoints-zero-auth-trade-id 的最后一环：
> 该条目判据只到「零鉴权可达业务层（10008/10009）」，未证明写面能否真推进支付态。
> 本条给出结论：**对真实自控待支付单不成立**，服务端在推进前做链上交易核验。

## 前置（本次实测获取自控 trade_id 的唯一可行路径）
GMPay 自身两个建单入口 `/payments/{gmpay,epay}/v1/order/create-transaction` 恒
401 `{"status_code":401,"message":"signature verification failed"}`（需 api_keys secret，见 KB 27868），
`/payments/gmpay/v1/config` 也不泄露 pid。因此 trade_id 只能从**上游品牌下单链路**取得：

```bash
API=https://api.<平台域>; SITE=<品牌站域>          # 本次 api.ailighthousehub.com / chatgpt360.pro
A=$(curl -s --noproxy '*' "$API/api/content/site?host=$SITE" -H "X-Site-Host: $SITE" \
    | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["siteAssertion"])')   # 174B 匿名可领
# 建单（自控邮箱 + 6 位数字 password），得 orderNo / lookupToken
curl -s --noproxy '*' -X POST "$API/api/orders" -H "Content-Type: application/json" \
  -H "X-Site-Host: $SITE" -H "X-Site-Assertion: $A" -H "Origin: https://$SITE" \
  -d '{"email":"<自控邮箱>","password":"<6位>","sku":"SKU-WARRANTY","quantity":1,
       "source":"'$SITE'-web/LIST-000028","device":"pc","locale":"zh-CN",
       "idempotencyKey":"<uuid4>"}'          # → 201 status=pending_payment
# 取 crypto 意图，回吐 cashierUrl（trade_id 就在这里）
curl -s --noproxy '*' -X POST "$API/api/orders/<orderNo>/crypto-intent" \
  -H "Content-Type: application/json" -H "X-Site-Host: $SITE" -H "X-Site-Assertion: $A" \
  -H "X-Order-Lookup-Token: <lookupToken>" -d '{"network":"tron"}'
# → data.order.cryptoPayment.cashierUrl = https://<gmpay-host>/pay/checkout-counter/<trade_id>
```

## 决定性实验（4 发判死）
```bash
H='https://<gmpay-host>'; TID='<cashierUrl 里的 trade_id>'
curl -s --noproxy '*' "$H/pay/check-status/$TID"                 # 基线 200 {"status":1}
curl -s --noproxy '*' -X POST "$H/pay/submit-tx-hash/$TID" -H 'Content-Type: application/json' \
     -d '{"block_transaction_id":"deadbeef...(64hex 全假)"}'      # 400/133B 10038
curl -s --noproxy '*' -X POST "$H/pay/submit-tx-hash/$TID" -H 'Content-Type: application/json' \
     -d '{"block_transaction_id":"abc"}'                          # 400/133B 10038（同判！）
sleep 12; curl -s --noproxy '*' "$H/pay/check-status/$TID"        # 仍 {"status":1}
curl -s --noproxy '*' -X POST "$H/pay/switch-network" -H 'Content-Type: application/json' \
     -d '{"trade_id":"'$TID'","network":"bsc","token":"USDT"}'    # 400/119B 10014
```

## errno 判据补全（v2.0.0 实测，勿误读）
| errno | 文案 | 形态 | 含义 |
|---|---|---|---|
| 10008 | order does not exist | 400/119B | 已查订单表，单不存在 |
| 10009 | failed to parse request params | 400/129B | 仅到参数绑定层 |
| 10013 | order is not awaiting payment | 400 | 单存在但状态不对 |
| **10038** | **manual payment verification failed** | **400/133B** | **已进人工付款核验并链上回查失败——不是参数错误** |
| **10014** | **chain is not enabled** | **400/119B** | 链开关未启用，用于测跨链 switch |

关键：64hex 伪值与 3 字符裸串返回**同一 errno 10038、同一 133B** ⇒ 端点无长度/格式前置校验，
直接进业务核验分支，被服务端链上查证否掉。这是「服务端不采信客户端 tx hash」的直接证据。

## 结论与影响口径
- 零鉴权直达业务层成立（10009/10008/10038/10014，全程无 401/403），属 medium 面；
- 「零支付 → 已支付」**不成立**，订单 status 恒 1，payment_url 仍空，无回调/交付触发；
- 该支路封盘，勿再为「提交伪 tx hash 翻 paid」派意图。要翻转只能拿到**真实链上转账**或
  GMPay 后台 api_keys secret（后者见 KB 27868/27964 的 admin 面情报）。

## 副作用与纪律
必须用**自控单**（自建、未付款、不碰他人 trade_id）；不真实支付；不调 admin
mark-paid/resend-callback；≤14 发、串行 ≥3s、不并发、`--noproxy '*'` 直连。