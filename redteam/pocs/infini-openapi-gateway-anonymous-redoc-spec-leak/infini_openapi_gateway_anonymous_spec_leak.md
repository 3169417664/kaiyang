# INFINI openapi / gateway 匿名 OpenAPI 契约泄露

## 现象

生产环境两个业务域各挂一套 Redoc + spec，无 Cookie、无 Authorization、无 Ed25519 签名即可读取：

| 入口 | HTTP | size | 内容 |
|---|---|---|---|
| `GET https://openapi.infini.money/v1/public/acquiring/api.json` | 200 | 66869 | openapi 3.0.0，paths **35** 条，title `infini-payment-service` |
| `GET https://gateway.infini.money/developer/api.json` | 200 | 140602 | openapi 3.0.0，paths **63** 条 |
| `GET https://openapi.infini.money/v1/public/acquiring/swagger` | 200 | — | Redoc HTML，`<redoc spec-url="/api.json">` |
| `GET https://gateway.infini.money/developer/swagger` | 200 | — | 同上 |

## 路由清单（实测导出）

### payment-service（openapi.infini.money，35 paths）

```
GET      /currency
GET      /currency/onramp/config
GET,POST /order
GET      /order/list
POST     /order/token/reissue
PUT      /order/{order_id}/customer-email
POST     /order/{order_id}/send-receipt
GET,POST /payment
GET,POST /payment/binance
GET      /payment/list
POST     /payment/quote
POST     /paymentlink/checkout
GET      /paymentlink/info
GET      /refund-claims/{token}
POST     /refund-claims/{token}/address
GET,POST /shopify/order
GET      /shopify/store/style
GET,POST /subscription
POST     /subscription/binance-pay
POST     /subscription/cancel
GET      /subscription/checkout
GET      /subscription/invoice/checkout
POST     /subscription/unsubscribe
POST     /support/contact
POST     /support/customer
GET      /v2/acquiring/currency
GET,POST /v2/acquiring/order
GET      /v2/acquiring/order/list
POST     /v2/acquiring/order/token/reissue
GET,POST /v2/acquiring/payment
GET      /v2/acquiring/payment/list
POST     /v2/acquiring/payment/quote
GET,POST /v2/acquiring/subscription
POST     /v2/acquiring/subscription/cancel
GET      /v2/acquiring/subscription/invoice/checkout
```

### developer API（gateway.infini.money，63 paths，节选完整前缀族）

```
GET,POST,PUT /api/v1/cashier
GET          /api/v1/cashier/binance-pay-sites
GET          /api/v1/cashier/fee-rates
GET,PUT      /api/v1/cashier/payment-exceptions
POST         /api/v1/cashier/payment-modes/toggle
POST         /api/v1/demo/cashier-order
GET          /api/v1/fiat/gatefi/quote
GET          /api/v1/fiat/onramp/config
POST         /api/v1/kyc/gatefi/kyc/submit
GET,PUT      /api/v1/notification-settings
GET,PUT      /api/v1/order-thresholds
POST         /api/v1/order/export
POST         /api/v1/order/payment-activity
GET          /api/v1/order/{OrderId}/detail
POST         /api/v1/order/{OrderId}/manual-mark-paid
GET          /api/v1/osl/area-code
GET          /api/v1/osl/cards
POST         /api/v1/osl/card/bind-token
DELETE       /api/v1/osl/card
GET          /api/v1/osl/config
GET          /api/v1/osl/crypto-list
GET          /api/v1/osl/kyc-status
POST         /api/v1/osl/kyc/submit
POST         /api/v1/osl/order
GET          /api/v1/osl/order/status
POST         /api/v1/osl/order/with-quote
POST         /api/v1/osl/quote
POST         /api/v1/osl/quote/realtime
POST         /api/v1/osl/waken-params
POST         /api/v1/payer/apple-pay/validate-merchant
GET          /api/v1/payer/cards
POST         /api/v1/payer/card/bind-token
DELETE       /api/v1/payer/card
GET          /api/v1/payer/kyc-status
POST         /api/v1/payer/kyc/information
POST         /api/v1/payer/kyc/submit
POST         /api/v1/payer/kyc/sumsub-token
POST         /api/v1/payer/order
GET          /api/v1/payer/order/status
POST         /api/v1/payer/order/with-quote
POST         /api/v1/payer/payment
POST         /api/v1/payer/quote
POST         /api/v1/payer/quote/realtime
POST         /api/v1/payer/session/validate
POST         /api/v1/payer/waken-params
POST         /api/v1/paymentlink/create
DELETE       /api/v1/paymentlink/delete
GET          /api/v1/paymentlink/detail
GET          /api/v1/paymentlink/list
PUT          /api/v1/paymentlink/toggle-status
PUT          /api/v1/paymentlink/update
GET          /api/v1/shopify/oauth/callback
GET          /api/v1/shopify/oauth/check
POST         /api/v1/shopify/oauth/check/webhooks/app/uninstalled
POST         /api/v1/store/:storeId/config
GET,POST     /api/v1/stores
DELETE,GET,PUT /api/v1/stores/:storeId
POST         /api/v1/stores/:storeId/install
GET          /api/v1/subscription/detail
POST         /api/v1/subscription/export
POST         /api/v1/subscription/list
GET          /api/v1/test
POST         /payment
```

## 复现命令

```bash
# 1) 匿名取 spec（不要带任何凭据，否则无法证明是匿名可读）
curl -sS -D - https://openapi.infini.money/v1/public/acquiring/api.json -o openapi_payment.json
curl -sS -D - https://gateway.infini.money/developer/api.json   -o gateway_developer_api.json

# 2) 校验与提清单
python3 - <<'EOF'
import json
for f in ("openapi_payment.json", "gateway_developer_api.json"):
    d = json.load(open(f))
    print(f, d.get("openapi"), len(d.get("paths", {})))
EOF

jq -r '.paths|to_entries[]|.key as $p|.value|to_entries[]
       |select(.key|test("get|post|put|delete|patch"))
       |"\(.key|ascii_upcase) \($p)"' gateway_developer_api.json
```

## 上游映射的反向佐证

checkout 前端 chunk 中 `/api/proxy` 被映射到 `https://openapi.infini.money/v1/public/acquiring`，所以：

```bash
curl -sS -i https://checkout.infini.money/api/proxy/swagger
# HTTP/2 500，body: Unexpected token '<', "<!DOCTYPE "... is not valid JSON
```

原因：BFF 把上游返回的 Redoc HTML 当 JSON 解析。这条 500 本身就是"该文档面存在且被反代"的旁证。

## 边界与后续方向

- 文档**不含** internal/admin/ledger 等隐藏命名空间，属于接口测绘/信息泄露，不直接等于业务数据泄露。
- 价值在于给出精确的 path、参数名与 request/response schema：
  - `/api/v1/order/{OrderId}/detail`、`/api/v1/paymentlink/detail`、`/api/v1/subscription/detail` → IDOR 对照点；
  - `/api/v1/osl/*`、`/api/v1/payer/*` → 卡/支付主体，关注 card_id、token、kyc 字段；
  - `/api/v1/order-thresholds`、`/api/v1/notification-settings` → 组织级配置写接口，关注权限门；
  - `/api/v1/order/export`、`/api/v1/subscription/export` → 导出类接口，关注越权与注入。
- 后续对每个接口做无凭据/低权限/跨组织三次对照，再判定是否升级为越权或资金类漏洞。
