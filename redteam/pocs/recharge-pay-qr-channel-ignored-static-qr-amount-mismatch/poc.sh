# 代充平台 /api/content/pay-qr：channel 只是白名单闸门、v 决定出图
# + 静态个人码无金额 ⇒ 应付/实付口径不一致（记账口径缺陷）

## 前置
- 统一下单 API 域 `api.<平台域>`，前端站点通过 `X-Site-Host: <品牌站域名>` 路由（多品牌共用一套后端）
- 零账号 / 零 Cookie / 零 Authorization / 零 X-Site-Assertion 即可读收款码
- `v` 是 64hex，取自**自有**订单 `POST /api/orders/{orderNo}/fiat-intent` 响应里的 `paymentCodeImage` URL
- curl 一律 `--noproxy '*'` 直连（走记录型/mitm 代理会被改写或不录制）

## Step 0 · 自建一笔测试单，取 v 与金额口径

    curl -sS --noproxy '*' -X POST "$API/api/orders/<orderNo>/fiat-intent" \
      -H "X-Site-Host: $SITE" \
      -H "X-Order-Lookup-Token: <lookupToken>" \
      -H 'Content-Type: application/json' \
      -d '{"method":"alipay_qr"}'

关注字段：

    "payableAmount":"¥<A>"            # 应付
    "paymentAmount":"¥<B>"            # 实付（与 A 不等）
    "fiatPaymentMethods":[{"method":"alipay_qr","feeRateBps":0,
                           "serviceFeeAmount":"¥0.00","finalAmount":"¥<B>"}, ...]
    "paymentCodeImage":"https://<api域>/api/content/pay-qr?channel=alipay_personal&v=<64hex>"

## Step 1 · channel 是否参与选图（核心判据）

    V=<64hex>
    curl -sS --noproxy '*' -o a.bin -w '%{http_code} %{size_download}\n' \
      "$API/api/content/pay-qr?channel=alipay_personal&v=$V"
    curl -sS --noproxy '*' -o b.bin -w '%{http_code} %{size_download}\n' \
      "$API/api/content/pay-qr?channel=wechat_personal&v=$V"
    sha256sum a.bin b.bin

实测：两发均为 200 / image/jpeg / 47342B / **同一 sha256** —— 换成 `wechat_personal`
仍返回同一张**支付宝**码。反向（`channel=alipay_personal` 配一个微信 v）返回微信码。
⇒ `v` 唯一决定取哪张码，`channel` 只做白名单闸门，两者语义完全脱钩。

后果：订单页 `paymentChannelLabel` 显示「微信」的 `paymentCodeImage`，把 channel 改成
`alipay_personal` 后仍取同一张微信码；反之亦然。付款人按标签付款就会付错通道。

## Step 2 · 白名单边界（排除「通配放行」误判）

以下全部 404 / content-length 0（9/9）：

    channel=alipay_qr & v=<有效 v>
    channel=wechat_qr & v=<有效 v>
    channel=alipay_quick / wechat_quick & v=<有效 v>
    channel=            （空值）
    缺 channel
    缺 v
    v=deadbeef...（64hex 但不存在）
    v=<前 8 位>（截断）
    HEAD 同 URL（只注册 GET）

⇒ 不存在「换个 channel 枚举其他商户码」的路径，影响面限定在两个 `*_personal` 档。

## Step 3 · 解码二维码载荷（静态个人码，无金额）

python3 + opencv（或任意二维码库）读 a.bin / b.bin：

    载荷形态： https://qr.alipay.com/<id>   或   wxp://<id>
    载荷内容： **只有收款账户标识**，不含金额、不含订单号、不含商户号

⇒ 付款人扫码后必须手填金额；服务端拿不到「这笔静态码回执对应哪个订单」，
只能依赖金额尾数或纯人工核对。

## Step 4 · 应付 vs 实付：差额无费率依据

三笔**自有**测试单的 fiat-intent 实测：

| 订单 | payableAmount | paymentAmount | 差额 | 比率 |
|---|---|---|---|---|
| 单 1 | ¥109 | ¥108.73 | ¥0.27 | 0.248% |
| 单 2 | ¥78  | ¥77.03  | ¥0.97 | 1.244% |
| 单 3 | ¥154 | ¥153.09 | ¥0.91 | 0.591% |

三笔差额比率互不相同；而同响应里 `alipay_qr` / `wechat_qr` 的
`feeRateBps=0`、`serviceFeeAmount="¥0.00"`、`finalAmount == paymentAmount`
—— 手续费口径（1.5% 只出现在 `alipay_quick`/`wechat_quick`）解释不了这些差额，
构成对账缺口。

## Step 5 · 码池极小、跨订单复用

三笔单累计只出现 3 个 v（2 个支付宝 + 1 个微信），其中两笔**不同**订单拿到同一个
支付宝 v ⇒ 按池轮换而非一单一码。单码被冻结，全站群同时失去收款能力。

## Step 6 · 跨品牌 / 无认证 / 缓存面

- `X-Site-Host` 换 5 个品牌域、不传、甚至伪造 `nonexistent-fake-12345.example`：
  8/8 全 200 / image/jpeg / 47342B / sha256 全同 —— 完全匿名且跨品牌共用同一收款账户。
- `HEAD` 同 URL → 404 text/plain（只注册 GET）；`If-None-Match: "<v>"` → 304；
  `cache-control: public, max-age=604800, immutable` ⇒ 收款码 URL 作为「凭证本身」
  可被任何中间缓存/CDN/日志留存 7 天以上。

## 定性
支付渠道绑定与对账口径缺陷（business logic），不是认证绕过、不是免费拿货。
价值：① 渠道标签可被改成指向另一通道的个人账户，用户按标签付款即错付；
② 静态码无金额使自动对账不可能，差额无费率依据；③ 收款码池小且跨站共享，单点冻结全站失能。