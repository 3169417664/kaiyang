# Epay 系微信支付 v2 回调验签差分（以 pay.dtyuedan.cn 为实测实例）

> 同族支付宝侧对应判据见 kb#29346 / fact 137886（4B 纯文本 `fail`）；本条补微信侧。

## 0. 结论（本实例）

**微信 v2 回调验签在位且 sign 为强制项。** 三发 sign 变体（缺失 / 32 个 0 / 随机 32hex）响应逐字节相同 = 统一拒绝分支，无差分逃逸；订单状态未被改写。

## 1. 前置：必须先绑 channel（最大假阴性来源）

```bash
H='https://pay.dtyuedan.cn'; IP='81.71.88.37'
C=(--noproxy '*' -skS -m 45 --http1.1 --path-as-is --max-redirs 0 --resolve "pay.dtyuedan.cn:443:$IP" -A "$ARTEX_UA")
R=(-H "Referer: $H/user/" -H 'X-Requested-With: XMLHttpRequest' -H "Origin: $H")

# ① 匿名建单（本实例 init 强依赖同域 Referer，零 Referer 是 nginx 403/9B）
curl "${C[@]}" "${R[@]}" -c ck.txt "$H/user/testpay/init"          # 280B csrf_token=32hex
curl "${C[@]}" "${R[@]}" -b ck.txt -c ck.txt \
  --data "money=0.01&typeid=1&csrf_token=<32hex>" "$H/user/testpay/submit"   # 96B 返回 19 位 TN

# ② 绑微信通道（typeid=2 是 paytype id，不是 pre_channel.id！）
curl "${C[@]}" -b ck.txt "$H/payment/submit?typeid=2&trade_no=$TN&retry=1"
#   → 200/1489B <title>跳转中</title> + window.location.replace('/pay/qrcode/<TN>/')
#   ⚠️ 偶发 25s 超时 curl(28)/000：重试一次即成功（实测 2.87s），别当阻断

# ③ 阳性对照：通道是否真的生效
curl "${C[@]}" "$H/pay/qrcode/$TN/"          # 200/14810B <title>微信扫码支付</title> ¥0.01
#   绑前同 URL = 200/1839B「当前支付通道信息不存在」(md5 af1d5bac)
```

**未绑通道时投任何 notify 内容 → 一律 1839B「当前支付通道信息不存在」**，插件 notify() 零执行。这一档证明不了任何验签强度。

## 2. 三档互斥判据（绑通道后）

| 投递内容 | 响应 | 判读层 |
|---|---|---|
| `<xml></xml>`（空 XML） | 200 / **100B** / md5 e7bb75d9 / `FAIL` + `XML_ERROR` | XML 解析层先拒 |
| 规范 v2 报文 + **不存在的 19 位单号** | 200 / **1869B** HTML「该订单号不存在，请返回来源地重新发起请求！」/ md5 4bf8a9a7 | 订单存在性层（**先于验签**） |
| 规范 v2 报文 + **存在的自建单** + 伪 sign | 200 / **109B** / md5 03a2d354 / `FAIL` + `签名校验失败` | **验签层执行** |
| 规范 v2 报文 + 存在单 + **正确 sign** | 预期 `SUCCESS`（需服务端 APIv2 密钥，本轮未具备） | 通过档（未测） |

判据：109B 与 100B 同属 `<xml>` 族但 return_msg 不同（`签名校验失败` vs `XML_ERROR`），说明 body 被真实解析并路由进验签分支——**这比只投空 body 拿到 98B `FAIL/NO_DATA` 强得多**，后者只证明方法存在。

## 3. sign 差分：三发必须 md5 全同

```
sign 缺失      → 109B md5 03a2d354
sign=32 个 0   → 109B md5 03a2d354
sign=随机32hex → 109B md5 03a2d354
```
逐字节相同 ⇒ 统一拒绝分支且**不泄漏**是「缺 sign」还是「sign 错」⇒ 无枚举/时序差分面。
若出现「缺失 sign 报 A、错误 sign 报 B」，那才是可比较的分支，值得继续做 sign 计算逻辑审计。

## 4. 附带产出：第 4 条零凭据订单存在性 oracle

对任意 19 位数字串投一发规范 XML（**无需 sign、无需真实商户参数**）：
- 存在 → 200/**109B** XML「签名校验失败」
- 不存在 → 200/**1869B** HTML「该订单号不存在」

字节差 1760B，比 `/pay/refund/{n}/` 的 1845B vs 1869B（仅差 24B）稳得多。前提仍是该单/该通道已绑 channel。

## 5. 状态复核（唯一真判据）

```bash
curl "${C[@]}" "${R[@]}" "$H/user/testpay/success?trade_no=$TN"
#   200/42B {"code":400,"msg":"订单未完成支付"}    ← 伪造后仍为此 = 未被改写
```
勿用 `/gold?out_trade_no=` 判状态：它是不校验 status 的静态模板，未付款单同样渲染「¥0.01 支付成功！」（见 kb#28412 / finding 3806）。

## 6. 边界

- 成立：sign 缺失/全 0/随机 三形态均被拒，订单状态未推进 ⇒ 匿名伪造回调改写订单状态不通。
- 未测：`sign=空串`（预算 12 发用尽）、`sign=md5(空 key)`（支付宝侧已测，见 fact 137886）、用泄露的 APIv2 密钥正确签名（密钥未取得，fact 143843 仅证服务端持有效密钥）。
- 未做：真实支付回执正样本（上游 `[NOAUTH] 商户号该产品权限未开通`，fact 143843）。