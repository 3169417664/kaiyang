# 结论

`POST /api/accounts/invoice/{invoiceId}/sponsored_payment_eip_3009` 存在**发票级资格门**：`HTTP 409 {"status":"invoice_not_sponsorable","message":"This invoice cannot be paid with gas sponsorship"}`，97B，etag `W/"61-c6Vlgv0sXBfy37GK9lMIS7Vo8DU"`。

## 判定顺序（实测）

| 层 | 现象 |
|---|---|
| 资格门 | 409 `invoice_not_sponsorable`（deposit/零价票命中） |
| accessToken | 404 `not_found` |
| 验签 | 400 `bad_signature` |
| 金额绑定 | 400 `wrong_amount` + `expected` |
| 防重放 | 409 `authorization_already_used` |
| 全过 | 502（上游结算崩溃，授权仍被记录） |

## 决定性证据（同票双值对照）

票 `c42b0af1-4a21-43cb-bab4-4d5a87d31fe2`：A 账号、`payment_method=usdc_base`、`price=0`、`pay-to=0x4FBb4fD96568824E8fb04D76BC60aB6f1e9C315c`、`accessToken=XX5ClhdhmOTS6hSO4if6`、`status=unpaid`、`expirationTime=1794358227517`（未过期）、`orders[0]=6af383933af3e4d9546a6f2c status=created/delivered=false`。

签名：EIP-712 TransferWithAuthorization，domain `name="USD Coin" / version="2" / chainId=8453 / verifyingContract=0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913`，`from=0x2c7536E3605D9C16a7a3D7b1898e529396a65c23`，本地 ecrecover `MATCH=True`。

- `value=0` → **409 invoice_not_sponsorable**
- `value=10000`（重签、其余不变）→ **409 同一响应、同 etag、逐字节同构**

⇒ 资格门先于验签与金额绑定，与授权内容无关。

## 建票路径（零价票来源）

```bash
POST https://api.bitrefill.com/v2/accounts/deposit
Authorization: Bearer <OWN_API_KEY>
{"currency":"USD","payment_method":"usdc_base"}     # 省略 amount
→ 200 {"data":{"id":"<INV>","payment":{"address":"<PAY_TO>","price":0,"status":"unpaid"}}}
```

显式 `amount:100` 走同一 handler，`payment.price=100000000`（100 USDC，6 位精度）。

## 影响界定

- 非漏洞、非绕过：`invoice_not_sponsorable` 是正确拒绝。零价票在 sponsored 面与 `/v2/invoices/{id}/pay` 的 balance 门双重封堵。
- **不能外推的缺口**：本轮未取得任何一张「可赞助」的票（唯一 price>0 的 target-usa 票已 expired），故「非 deposit 类商品发票是否可赞助」「可赞助票 + price=0 是否可零值结算」仍属**未测非阴性**。下一轮先用一张新鲜未过期的真实品牌 usdc_base 票打一发，看是否返回 404/400/502 而非 409，以确认资格门是否仅限 deposit/top-up 类。

## 复用要点

1. 打该端点先判票种：拿到 `invoice_not_sponsorable` 立即换票，不要在签名上反复调。
2. 建零价票最省事的路径是 `POST /v2/accounts/deposit` 省略 `amount`。
3. 取发票 `accessToken` 必须走 www `GET /api/accounts/invoice/{id}`（Bearer 视角不含该字段，缺 token → 404）。
4. 脚本 `mk_auth.py`：纯 Python secp256k1 + EIP-712 + ecrecover 自校验，无第三方依赖。