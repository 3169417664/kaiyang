## 结论
`POST /api/v1/public/orders` 在「同 wechatId 已有未关闭订单」时：
- 提交 queryPassword 与库内值不符 → `400 / 116B`，body 仅 `{"detail":"该微信号已有未关闭订单，请使用原订单查询密码查询并取消/完成后再提交。"}`，detail 为字符串，**不含 order / productId / amount / queryPassword / paymentRemark 任何一项**。
- 提交 queryPassword 与库内值一致 → `409 / 1215B`，`detail.order` 为完整订单对象，含 `queryPassword` 明文。

## 为什么 409 不算信息泄露（字段级证据）
对同一张自建单 `HZ20261113205252C8F8` 做键集与取值 diff：
```
p1 建单 200 keys(48)
409 多出: ['trafficSource']
409 缺失: ['canContinuePayment','paymentExpiresAt','paymentExpiryStatus','paymentRemainingSeconds','subscriptionTimeline']
共有字段中取值不同的: 无
```
即 409 回吐的敏感字段（id / queryPassword / paymentRemark / amount / createdAt / wechatId）在**建单成功的 200 响应里就已原样返回**，而建单 200 是零凭据攻击者本就能拿到的。所以 409 对"已经知道密码的人"零增量，对"不知道密码的人"不可达。

## oracle 判据（跨单跨时稳定，与 finding 3614 完全同 sha）
| 请求 | 响应 | sha256[:16] |
|---|---|---|
| sync {本单, 正确密码} | 400 / 31B `{"detail":"订单号不存在"}` | 4860ef6ed16b0122 |
| sync {本单, 错误密码} | 400 / 46B `{"detail":"订单号或查询密码不正确"}` | 44bb9e8f35e5d46c |
| sync {随机单号, 任意} | 400 / 28B `{"detail":"订单不存在"}` | d0094bb494ede22c |
| query {本单, 错误密码} | **404** / 46B，与 sync 46B **同 sha** | 44bb9e8f35e5d46c |

## 真正更宽的信道（读整单不需要 orderId）
```
POST /api/v1/public/orders/query
{"wechatId":"zzprobe207x1","queryPassword":"<正确>"}     # 无 orderId
→ 200 / 1214B，完整整单（含 queryPassword 明文）
```
因此 `/orders/query` 同时是「二值密码 oracle（200/1214B vs 404/46B）」和「命中后的整单读取器」。

## 攻击链的唯一瓶颈
wechatId（公开）+ 弱口令在线猜解（min_length=4、无复杂度、无 max_length、无失败计数/锁定）。本任务禁爆破，未做概率评估。

## 未测格（后续可做）
1. `useWallet` / `invoiceRequested` / `affiliateCode` 的行为联动（响应 schema 中均为默认值 null/false/0.0，字段被承认但未激活）。
2. 同一 wechatId 存在多笔未关闭单时，409 返回全部还是仅一笔。
3. `trafficSource` 在 409 中由本次请求合并进库内订单对象——若日后存在二次写入路径需检查是否可污染他人订单。