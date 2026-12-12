# fe.i6ls.com 收银台三跳链路与 trade_no 零凭据订单详情 oracle

## 一句话结论
`qr_code` 里下发的 `https://fe.i6ls.com/pay/jspay/<trade_no>/` **不是收银台本身**，非微信 UA 下必 302 到微信 OAuth；真收银台是第三跳 `/pay/qrcode/<trade_no>/`。该页零凭据按 trade_no 回吐订单金额/商品名/创建时间，并对不存在单号给出可分的错误页 → 订单号存在性 oracle + 订单详情读取。而订单域侧（`/api.php` act=order|query）被商户密钥前置拦截，**零签名查单不成立**。

## 三跳链路（实测）
```
GET /pay/jspay/2026111216333299925/
 → 302 Location: https://open.weixin.qq.com/connect/oauth2/authorize?appid=wx4a43255af37332e2&redirect_uri=https%3A%2F%2Ffe.i6ls.com%2Fpay%2Fjspay%2F2026111216333299925%2F&response_type=code&scope=snsapi_base&state=STATE#wechat_redirect
│   （Server: nginx / EO-LOG-UUID / EO-Cache-Status: MISS，Tencent EdgeOne）
├─ 旁路 GET /pay/submit/2026111216333299925/ → 200 / 1489B，title=跳转中
│    <script>window.location.replace('/pay/qrcode/2026111216333299925/');</script>
└─ 真收银台 GET /pay/qrcode/2026111216333299925/ → 200 / 14810B
     title=微信扫码支付；¥179.00；购买物品=AI 大模型会员；
     商户订单号=2026111216333299925；创建时间=2026-11-12 16:33:32；
     JS 内 code_url 就是支付链接本身，前端 jquery.qrcode 渲染；水印「不是自己打开得二维码全是骗子」
```

## 两态判据（本次唯一新增 oracle）
| 请求 | 状态/长度 | 正文关键 |
|---|---|---|
| `GET /pay/qrcode/<真实trade_no>/` | 200 / **14810B** | `¥179.00` + 购买物品 + 商户订单号 + 创建时间 |
| `GET /pay/qrcode/<trade_no+1>/` | 200 / **1869B** | `<title>站点提示信息</title>` + `该订单号不存在，请返回来源地重新发起请求！` |

- 零凭据、零 Cookie、零签名，纯路径参数。
- `trade_no` 形态 = `yyyyMMddHHmmss`(14位) + 5 位序列（本例 `20261112163332` + `99925`）→ **时间窗内可预测**。
- 该页同时泄露支付链接本身（`code_url`），即拿到单号即可点开付款页。

## 已知无 oracle 的旁支（别重复踩）
- `GET /payment/check_status?trade_no=<真单>` → 200 / 29B `{"code":-1,"msg":"未付款"}`
- `GET /payment/check_status?trade_no=<伪单>` → 200 / 29B **md5 完全相同**（`5eea616ea6dd3b1d70275104707e4eeb`）→ 不区分存在性
- `GET /payment/check_status`（空参）→ 200 / 32B `{"code":-2,"msg":"No trade_no!"}`
- 付款成功后走 `window.location.href=data.backurl`，该分支需真实支付才能观察（本次未付款）。

## 订单域侧：零签名查单不成立
```
GET /api.php?act=order&pid=1001&key=<32个0>&out_trade_no=2026111216333299925 → 200/38B {"code":-3,"msg":"商户密钥错误"}
GET /api.php?act=query&pid=1001&key=<32个0>&out_trade_no=2026111216333299925 → 200/38B 同上（md5 b3119e374cfb76e05767502cf6ab7a8d）
```
→ 密钥校验**前置于**订单读取，未回吐任何金额/状态/商户字段。KB 28193 的三 oracle 同批复验逐字节一致（`act=zzz91407`→27B `No Act!`；`pid=1001`→38B 商户密钥错误；`pid=99999999`→37B 商户ID不存在）。

## payment_no ↔ trade_no
无字符串对应关系：`payment_no = <上游订单号>_<渠道序号>`（如 `GETGPT20261112YVS1AU5D41EA0B_1`），收银台 `trade_no = <yyyymmddHHMMSS><5位序列>`。收银台全链路只用 trade_no，从不出现 payment_no 或上游单号；两者互不可推导，只能靠上游 `/api/order/switch-payment-channel` 的返回做映射。

## 附带宽信息
- 微信开放平台 `appid=wx4a43255af37332e2` 经 302 Location 零凭据泄露，可与微信生态侧资产联动。

## 边界
本记录仅到「按已知/推测单号读取自己那笔的支付页」层面；未付款、未建单、未批量枚举 trade_no、未尝试商户密钥。收银台页本身是为付款人设计的公开页面（金额对持链接者可见属业务预期），真正的增量是**单号存在性可分 + trade_no 可预测**，严重度按 low。