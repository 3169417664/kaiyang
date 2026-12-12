# OffGamers secure 支付页 access_token / s 绑定失效 + 订单状态不校验

## 结论
`POST https://secure.offgamers.com/payment/index` 需要 `access_token` + `s` 两个参数：
- `s = <64hex>-<uid>-<oid>`，由服务端密钥签名，**绑定 uid+oid**（任意段篡改即 302，不可伪造）；
- 但服务端**不把 s 的 oid 与 access_token 对应订单交叉校验**（T1+S2、T2+S1 均渲染成功）；
- 且**渲染阶段不校验订单状态**（订单经 cancel-purchase 取消后，原 (token,s) 重放仍渲染可支付页并下发有效 pipwave token）。

属对象绑定 / 业务逻辑校验缺失（BFLA 类），严重度 low（未通关付费闭环）。

## 前置条件
1. 自建 OffGamers 账号及 www 登录会话（Cookie `OGMV4SESID`）；
2. 两张自建 **Pending** 订单（本例 C=9968524，oid 47845029 / 47845033）；
3. 从 https://secure.offgamers.com/ 首页取 `_csrf-checkout` Cookie；
4. 直连（`curl --noproxy '*'`，必要时换 IPv6 /64 规避风控），保留原始响应字节数用于比对。

## 步骤 0：建单，取得各自的 (access_token, s)
```http
POST /account/store-credit/index HTTP/2
Host: www.offgamers.com
Cookie: OGMV4SESID=<REDACTED>
Content-Type: application/x-www-form-urlencoded

customcurcode=GBP&customqty=10
```
```
GET /checkout/buyNow/confirmCheckoutSC
→ 302 Location: /en/checkout/buyNow/confirmCheckout?oid=<oid>

GET /en/checkout/buyNow/redirectToPG?oid=<oid>
→ 200 表单：
   access_token=<REDACTED>
   s=<64hex>-<uid>-<oid>
```
对第二张订单重复一次，得到 (T1,S1) 与 (T2,S2)。

## 步骤 1：基线渲染
```http
POST /payment/index HTTP/2
Host: secure.offgamers.com
Cookie: _csrf-checkout=<REDACTED>
Origin: https://secure.offgamers.com
Content-Type: application/x-www-form-urlencoded

access_token=<T1>&s=<S1>
```
期望：`HTTP/2 200`，body 含 `id="total-amount-column">&#163; 10.00` 与 pipwave token。记录字节数与 token 作为基线。

## 步骤 2：签名完整性（阴性对照，证明 s 不可伪造）
单一变量篡改，逐一发送：
- s 的 64hex 末位改一位；
- s 保留 hex、把 oid 段改成另一张自建单；
- s 的 uid 段改成本人另一账号；
- access_token 改一个字符。

期望全部：`HTTP/2 302`，`Location: https://www.offgamers.com/account/purchase/order/<s 中的 oid>`，无金额、无 pipwave token。

> 若这里出现 200，说明签名/参数根本没校验，属更强问题，需重新定性。

## 步骤 3：交叉配对（核心判据）
```http
POST /payment/index
access_token=<T1>&s=<S2>
```
```http
POST /payment/index
access_token=<T2>&s=<S1>
```
期望均 `200` + `£10.00`，且 **pipwave token 只随 access_token 变化**（T1+S2 的 token 与基线 T1+S1 完全相同）→ 证明 access_token 与 s 未交叉绑定。

## 步骤 4：订单状态不校验
```http
POST /en/account/cancel-purchase HTTP/2
Host: www.offgamers.com
Cookie: OGMV4SESID=<REDACTED>
X-Requested-With: XMLHttpRequest
Content-Type: application/x-www-form-urlencoded

orderId=<oid>
```
期望：`{"status":1,"message":"Order Has Been Cancelled"}`（两单各一次）。

随后**原样重放**步骤 1 的 (T1,S1)：
期望仍 `200` / `13195B` / `£10.00` / 与取消前**同一** pipwave token → 渲染阶段未校验订单状态。

## 判定标准
| 观测 | 结论 |
|---|---|
| 单变量篡改全 302 | s 带密钥签名、绑定 uid+oid，不可伪造 |
| T1+S2 / T2+S1 均 200 且金额正常 | access_token 与 s 未交叉绑定 ✔ |
| 取消后原对重放仍 200 + 有效 pipwave token | 渲染不校验订单状态 ✔ |
| pipwave token 随 access_token 变、不随 s 变 | 页面主体由 access_token 决定 |

## 失败常见原因
- 未带 `_csrf-checkout`、Cookie 域/Origin 不对 → 403 或跳登录；
- s 或 access_token 复制不全（截断）→ 302；
- 订单已过期/归档 → 302；
- 走系统代理或被 Akamai 归一化（体积/状态码漂移）→ 判据污染，务必 `--noproxy '*'` 直连并比对原始字节数。

## 影响边界（不要夸大）
- s 由服务端密钥签名，uid/oid 均不可改，**未证明可伪造 s 或改金额**；
- 未取得他人 access_token，**未证明可对他人待付单发起支付**；
- 未向 pipwave 提交真实支付，取消单只证明**渲染阶段**未校验，**真实扣款路径未验证**；
- 因此定级 low，取证止于两个自建账号/订单。
