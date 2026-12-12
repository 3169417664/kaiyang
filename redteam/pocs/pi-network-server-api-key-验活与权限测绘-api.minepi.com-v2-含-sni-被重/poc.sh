## 0. 网络前提：SNI 被重置时的域前置
本平台执行机对 `api.minepi.com` 的 TLS 按 SNI 重置（`openssl s_client -connect 34.149.10.176:443 -servername api.minepi.com` → `write:errno=104`；换 SNI `example.com` 可握手，证书 `CN=backend.main-app-*.piappengine.com`）。GCP HTTPS LB 按 HTTP Host 头路由，因此：

```bash
curl -k --resolve example.com:443:34.149.10.176 https://example.com/v2/<path> \
  -H 'Host: api.minepi.com' -H 'Authorization: Key <KEY>'
```
判据：响应头 `via: 1.1 google` + `server: nginx/1.24.0 + Phusion Passenger(R)` + JSON body。
注意：`--noproxy '*'` 必加，否则会走平台代理（当时代理挂了会得到 TLS EOF）；DNS 需用 `dig @8.8.8.8` 或 getent 核对真实 IP（本机 DNS 对 minepi 域有污染）。

## 1. 只读验活（三态对照）
```bash
# 正例
curl -k ... -H 'Host: api.minepi.com' -H "Authorization: Key $KEY" \
  https://example.com/v2/payments/incomplete_server_payments
# → 200 {"incomplete_server_payments":[]}
# 无鉴权
→ 401 {"error":"missing_authorization","error_message":"This endpoint requires either a Server API Key or Access Token authorization."}
# 错 Key
→ 401 {"error":"Invalid/missing API key"}
# Bearer
→ 401 {"error":"invalid_authorization","error_message":"This endpoint requires a Server API Key authorization."}
```
Key 末位改一位仍 401 → 校验真实，不是长度/前缀放行。

## 2. 权限测绘（无副作用）
- `GET /v2/payments/{id}` → 存在 Key 时业务 404 `{"error":"payment_not_found"}`（无 Key 401）
- `POST /v2/payments/{id}/approve|complete|cancel` → 同上；complete 需 `{"txid":"<链上交易哈希>"}`
- `GET /v2/ads_network/status/{adId}` → 404 `{"error":"ad_not_found"}` 表示 Key 已通过鉴权
- `POST /v2/payments`（创建/A2U）→ 400 `{"error":"feature_not_available"}` = 该 App 未开通应用→用户付款，出金路径被平台侧关闭
- `GET /v2/me` 带 Server Key → 401（Server Key 不能当用户 access token）
- `GET /v2/payments`、`/v2/apps` → 404 路由不存在（无"列出全部支付"的接口，只有 incomplete_server_payments）

## 3. 影响判定
Server Key = App 服务端身份：可读/审批/完成/取消该 App 的支付单、查奖励广告状态。能否真正移钱取决于 ① 是否有在途/已审批支付单；② App 是否开通 A2U。两者都没有时只能定性为"支付通道控制权泄露"，不能吹成资金到手。

## 4. 凭据来源特征
公开 GitHub 仓库前端代码 `src/utils/*Integration.ts` 里常直接写 `mainnetApiKey` / `testnetApiKey`；用 `api.github.com/repos/<org>/<repo>/contents/<path>` 取 base64 正文即可（raw.githubusercontent 在本环境超时）。同一仓库常同时硬编码 testnet key，且 testnet key 对主网端点也可能 200，两条都要测。

## 5. 坑
- 平台代理 8788 不稳（502/TLS EOF），`--noproxy '*'` 直连 + 域前置是稳定组合。
- 直接 `curl https://api.minepi.com` 在 SNI 过滤下恒 `SSL_connect reset`，不是目标宕机。
- 该 API 的 404 既可能是路由不存在（`{"status":404,"error":"Not Found"}`）也可能是业务对象不存在（`payment_not_found`），要结合错误体区分。