# Epay 回调面「正确形态」实测：notify/return 验签硬拒绝（阴性封账）

## 0. 一句话结论

`/pay/notify/{真单号}/` 与 `/pay/return/{真单号}/` 在**订单已绑定通道**后，对四类输入（无参 GET、真实支付宝 POST 字段集+空 sign、+伪造 344 字符 RSA2 sign、以及小整数通道形态）**一律收敛到同一个 4B `fail`（md5 `e11185b6e35c1b767174dc988aa0f179`）** 与 `1833B「支付宝返回验证失败」`，
且收银台 `/payment/submit` 前后仅 timestamp/sign 两行漂移、**没有任何已支付/交付态** ⇒ **回调验签在位，零成本入账不成立，这条链可以封账。**

## 1. 三条必须同时满足的前置（缺一则得到假阴性）

1. **第三段必须是 submit 现生成的真单号**，不是 init 返回的 17 位占位号，也不是 `1` / `2` 这种小整数。
   - 小整数走进的是「查不到订单 → 回落 `pre_channel.id`」分支，调的是那个通道插件的 notify()，与你的单无关。
   - 实测 `notify/1/` 与 `notify/TN/`（绑通道后）最终 md5 相同（`e11185b6e35c…`），说明两条分支最后汇入同一个验签前置点 —— 但**只有真单号形态才能同时用收银台翻转作判据**。
2. **必须先让订单绑定通道**。`testpay/submit` 落库的单 `channel=0`，此时两条回调入口都回 `200/1839B「当前支付通道信息不存在」`，插件方法体一行未执行。
   让 `channel` 变成非 0 的最省事办法：`GET /payment/submit?typeid=1&trade_no=<TN>`（走 `submit2.php` 的 update 分支）。
3. **直连源站**：`curl -sk --noproxy '*' --path-as-is --resolve <host>:443:<源站IP>`。走 mitm 代理对本族常 TLS EOF / 改写响应 ⇒ 全阴性假结论。

## 2. 四档判据矩阵（pay.clygen.com 实测字节）

| 形态 | 请求 | 响应 | 含义 |
|---|---|---|---|
| A 通道未绑定 | `GET /pay/notify/<TN>/`（订单 channel=0） | `200 / 1839B / md5 af1d5baca38394d89b0f4e75dcff770c`「当前支付通道信息不存在」 | 订单**存在**但未绑通道，方法体零执行 |
| A' 同 A，return | `GET /pay/return/<TN>/` | 与 A **逐字节相同** | notify/return 共用同一通道解析前置 |
| B 通道已绑定 | `GET /pay/notify/<TN>/` | `200 / 4B / md5 e11185b6e35c1b767174dc988aa0f179` 正文 `fail` | **验签前置拒绝** |
| B' 同 B，return | `GET /pay/return/<TN>/` | `200 / 1833B / md5 c9a2b8d66819e8327996a23ece362faf`「支付宝返回验证失败」 | 同步回跳同样验签 |
| C POST 完整字段集，sign 空 | `POST /pay/notify/<TN>/` 12 字段 | `200 / 4B / md5 e11185b6e35c…` `fail` | 与 B 同点 |
| D POST 完整字段集，sign=344 字符随机 base64 | 同上 | `200 / 4B / md5 e11185b6e35c…` `fail` | 结构像真签也无用 |
| E 翻转判据 | `GET /payment/submit?typeid=1&trade_no=<TN>` | `200 / 3555B` 仍 `title=跳转中` + `alipaysubmit`，与基线 diff 仅 timestamp/sign | **未翻转、未入账** |

POST 用的字段集（真实支付宝异步通知口径）：
`notify_id / notify_time / notify_type=trade_status_sync / trade_no / out_trade_no=<TN> / trade_status=TRADE_SUCCESS / total_amount=0.01 / receipt_amount=0.01 / buyer_id / app_id / sign / sign_type=RSA2`

## 3. 新增可复用判据档：1839B「当前支付通道信息不存在」

这是本族此前没有记录的一档，语义很明确：
- 与 **1869B「该订单号不存在，请返回来源地重新发起请求！」**（通道分支负侧）→ 该 19 位号在 `pre_order` 里**不存在**；
- 与 **1844B「支付插件方法不存在:<func>」**（func 负侧）；
- 与 **1836B「Undefined array key "trade_no"」**（方法体已执行且读参）；
- 三者都不同 ⇒ **1839B = 该 trade_no 在 pre_order 里真实存在，但 channel=0（未分配通道）**。

⇒ 构成一条「订单存在性 + 通道绑定状态」的零鉴权判据，**但前提是已知合法 19 位单号**（该站单号为 `date('YmdHis')+5位随机`，16.4bit 尾数，盲枚举成本高），故实际价值低于 `/payment/submit` 的 3565B/1869B 存在性 oracle，不建议为它单独立 finding。

## 4. 证伪条件

以下任一成立则本条不成立：
1. 用 **GET query** 携带完整真实字段集（而非 POST body）命中 success / 任何非 fail 业务文案 —— 说明 notify 只读 `$_GET` 而我未打到该信道；
2. 用该商户**真实 RSA2 私钥**签出的 sign 回 success；
3. 任一形态使 `/payment/submit?typeid=1&trade_no=<TN>` 翻为已支付/交付态。

本轮的观测边界是「空 sign 与伪造 sign 一律被拒」，**不是**「逐字看过验签代码校验商户公钥」。因此「notify 只读 `$_GET` 而忽略 `$_POST`」这一解释在现有证据下同样成立 —— 两种解释都只能得出「无任何输入可通过」，不能额外推出验签实现细节。剩余唯一未测信道：**GET query 携带完整字段集**（1 发即可区分）。

## 5. 常见坑

1. **拿 init 的 17 位占位号**去打 → 必落「订单号不存在」，会被误读成回调面关闭。
2. **拿小整数 `notify/1/`** → 走通道分支，与自建单无关（本族历史条目 §8 就是这么测的，结论方向对但推理错）。
3. **不先绑通道** → 恒 1839B「当前支付通道信息不存在」，会被误读成「验签很强」。
4. **拿 4B fail 的长度当唯一判据** → 它和「验签失败」和「参数缺失」都可能同形，必须配绑定前后两形态 + 收银台翻转判据。
5. **付款/扫码** → 全程不需要，成本 0；本类测试一律不得提交表单、不请求 openapi.alipay.com。