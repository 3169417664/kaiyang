# hazewang.cn：订单查询成功响应明文回显 queryPassword

## 一句话结论
`POST /api/v1/public/orders/query` 在查询成功时，会把请求里的 `queryPassword` **原样明文**写回响应体（`"queryPassword":"..."`），同时带出 `wechatId`、`paymentRemark`、`paymentTradeNo`。密码错误时返回 404 且不回显，说明不是无条件反射，而是「鉴权通过即回显」。

## 前置条件
- 匿名可达，无需账号/Cookie。
- 一条自己创建的订单：`orderId` 或 `wechatId` + 该单的 `queryPassword`（下单时自设）。
- `curl --noproxy '*'` 直连；该站经平台代理 TLS 握手会被中断，走代理必假阴性。
- 仅操作自建订单，不查询他人订单。

## 步骤 1：创建最小额未支付订单
```bash
curl -sS -k --noproxy '*' -X POST https://<target>/api/v1/public/orders \
  -H 'Content-Type: application/json' \
  -d '{"productId":"<在售最小额SKU>","quantity":1,"wechatId":"wxtest_<随机>","queryPassword":"<自设口令>","checkoutMode":"guest"}'
# 200 {"id":"HZ202611112157015AEC","amount":8.8,"paymentStatus":"pending","orderStatus":"pending_payment"}
```
判据：200 + `paymentStatus":"pending"`，不付款。记下 `id`。

## 步骤 2：查询并检查响应原文
```bash
curl -sS -k --noproxy '*' -X POST https://<target>/api/v1/public/orders/query \
  -H 'Content-Type: application/json' \
  -d '{"wechatId":"wxtest_<随机>","queryPassword":"<自设口令>"}'
```
判据：200，响应体出现 `"queryPassword":"<自设口令>"` 原文；同体含 `wechatId`、`paymentRemark`、`paymentTradeNo`。连续两次结果应一致。

## 步骤 3：阴性对照（证明不是无条件回显）
```bash
-d '{"orderId":"<上一步 id>","queryPassword":"wrongpass123"}'   # 404 {"detail":"订单号或查询密码不正确"}
-d '{"orderId":"<上一步 id>","queryPassword":""}'               # 404 同文案
-d '{"orderId":"HZ20260101000000000000","queryPassword":"x"}'   # 404 同文案
```
若错误密码也回显查询口令，则是无条件反射（另一种更严重实现）；本案为鉴权后回显。

## 步骤 4：订单号格式观测（放大因素）
本案样本：`HZ202611112157015AEC`、`HZ20261111215805885E`、`HZ2026111122012762EE` → `HZ + yyyyMMddHHmmss + 6位大写hex`。时间戳可推算，随机段 16^6；结合泄露的 queryPassword 可对同 `wechatId` 的订单做定向查询。注意：不得据此对他人订单做无授权枚举。

## 判据速查
| 观测 | 结论 |
|---|---|
| 成功响应含 queryPassword 明文 | 成立 |
| queryPassword 被打码/置 null | 不成立（已修复） |
| 错误密码也回显 | 更严重的无条件反射，另记 |
| 404 文案稳定 | 阴性对照成立 |

## 常见失败原因
1. **走平台代理**：TLS 握手失败/无流量记录 → 必须 `--noproxy '*'` 直连。
2. **productId 不存在或下架**：先 GET catalog 取在售最小额 SKU。
3. **字段契约不符**：`quantity` / `checkoutMode` 按站点实际要求调整；400 时读 `detail`。
4. **订单未真正创建**：没有返回 `id` 就不要进入查询步骤。
5. **把 404 当接口不存在**：`{"detail":"订单号或查询密码不正确"}` 是业务 404，接口本身是通的。

## 影响与边界
- 影响：订单查询双因子凭据（orderId/wechatId + queryPassword）中的口令被响应体二次泄露；配合可推算的订单号格式，放大订单枚举与后续查询风险。严重度 medium。
- 未取得：他人订单数据、后台权限、兑换凭证。仅自建单验证。