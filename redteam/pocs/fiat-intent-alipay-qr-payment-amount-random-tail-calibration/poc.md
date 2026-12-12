# fiat-intent 支付宝个人码档「应付 vs 实付」差额：定性校准（negative）

## 一句话结论

`POST /api/orders/{orderNo}/fiat-intent`（`method=alipay_qr`）返回的 `paymentAmount` /
`alipay_qr.finalAmount` 相对 `payableAmount` 有 ¥0.11~¥0.91 的向下削减，
**绝对差额非单调、比率随本金增大整体衰减、同额不同单差额不同**，唯一同时吻合的解释是
「随机尾数落在 ¥0.01~¥1.00」；所有已暴露费用字段均为 0，费率口径解释不了。

⇒ 真实缺陷仅为：**支付金额与应付金额不一致且无任何费用字段披露**（low，对账口径缺陷）。
⇒ **不是**「非线性金额塌陷」，**不能**据此主张可平移放大的资金缺口。
⇒ 与 kb#27876 的关系：该条已从 `/api/content/pay-qr` 侧记录同现象（3 个点：¥109→¥108.73、¥78→¥77.03、¥154→¥153.09）；
本条只补 9 点曲线、判定方法与本 negative 定性，不重复其「channel 只作白名单、v 决定出图」主体。

## 1. 前置条件

- 零账号 / 零 Cookie / 零 Authorization；`X-Site-Assertion` 由 `GET /api/content/site` 匿名下发
  （`X-Site-Host: <品牌站域名>`，约 174B，TTL 600s，Host 声明型，不绑会话/IP）。
- 必须有一笔**自有** `pending_payment` 订单：`POST /api/orders` 建单
  （body 的 `device` 字段客户端自填，缺则 400「下单设备信息缺失」），201 返回 `orderNo` 与 `lookupToken`。
- 取样必须落在 `paymentExpireAt` 之前：**创建后 30 分钟内**。超窗后该接口统一回
  HTTP 400 `{"success":false,"error":{"code":"INVALID_INPUT","message":"该订单当前不能选择付款方式。"}}`——
  这是业务支付窗口拒绝，**不是**风控/封禁，别误判。
- `curl --noproxy '*'` 直连；走记录型/mitm 代理会改写或丢失响应。

## 2. 最小复现

```bash
API='https://api.<平台域>'; SITE='<品牌站域名>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# 0) 匿名取站点凭证（600s 有效）
A=$(curl -sS --noproxy '*' "$API/api/content/site" \
      -H "X-Site-Host: $SITE" -H "Origin: https://$SITE" \
    | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["siteAssertion"])')

# 1) 对每笔自有 pending 单取一次支付意图
curl -sS --noproxy '*' -X POST "$API/api/orders/<orderNo>/fiat-intent" \
  -H 'Content-Type: application/json' \
  -H "X-Site-Host: $SITE" \
  -H "X-Site-Assertion: $A" \
  -H 'X-Order-Lookup-Token: <lookupToken>' \
  -H "Origin: https://$SITE" \
  -d '{"method":"alipay_qr"}'
```

重点读：

```
data.order.payableAmount                 # 应付
data.order.paymentAmount                 # 实付
data.order.paymentServiceFee             # 费用
data.order.invoiceFeeAmount / invoiceFeeRateBps
data.order.fiatPaymentMethods[] 中 method=alipay_qr 的：
  feeRateBps / serviceFeeAmount / finalAmount
data.order.paymentChannel                # alipay_personal
data.order.paymentProvider               # personal_code
```

## 3. 9 点实测曲线（同一实例，2026-11-11）

| payableAmount | paymentAmount = finalAmount | 差额 | 差额率 |
|---|---|---|---|
| ¥1 | ¥0.45 | -0.55 | -55.00% |
| ¥5 | ¥4.89 | -0.11 | -2.20% |
| ¥10 | ¥9.84 | -0.16 | -1.60% |
| ¥20 | ¥19.53 | -0.47 | -2.35% |
| ¥50 | ¥49.09 | -0.91 | -1.82% |
| ¥100 | ¥99.34 | -0.66 | -0.66% |
| ¥154 | ¥153.55 | -0.45 | -0.29% |
| ¥300 | ¥299.64 | -0.36 | -0.12% |
| ¥1000 | ¥999.71 | -0.29 | -0.029% |

补充对照：kb#27876 记录的另一笔 payableAmount=¥154 的订单为 ¥153.09（差额 -0.91）。
**同为 ¥154、差额 -0.45 vs -0.91** ⇒ 差额不是金额的确定性函数，这是判死「固定减项/固定比例/分段函数」的最强单条证据。

## 4. 判据：四类模型排除法

| 假设 | 数学特征 | 实测 | 结论 |
|---|---|---|---|
| 固定减项 | 绝对差额恒定 | 0.11~0.91 波动约 8 倍 | 排除 |
| 固定比例 | 比率恒定、绝对差随金额单调增 | 比率 55%→0.029%，且 ¥50 差 0.91 > ¥1000 差 0.29 | 排除 |
| 分段函数 | 段内绝对差恒定、段间跳变 | ¥5/¥10/¥20/¥50 同段内 0.11/0.16/0.47/0.91 各不相同 | 排除 |
| 随机尾数 ¥0.01~¥1.00 | 绝对差有界 ≤¥1 且非单调；比率 ≈ 尾数/本金，随本金增大整体衰减 | 全部点落在 ¥0.11~¥0.91；比率随量级衰减；同额不同单不同 | **吻合** |

判定要点：
1. **必须同时看绝对差和比率**。只看 ¥1→¥0.45 的 -55% 会误判为「非线性塌陷」；把本金放大到 ¥1000 后差额只有 -0.29，说明这只是分母效应。
2. **必须做同额重复样本**。同 payableAmount 两笔单差额不同（-0.45 / -0.91），任何确定性函数都无法解释。
3. 码 `v` 与差额无关：本批 ¥5/¥10/¥20/¥50 四笔共用同一个 `v`，差额仍各不相同；收款码池只有 2~3 个，按池轮换。

## 5. 费用字段对照（解释不了差额）

- `alipay_qr` / `wechat_qr`：`feeRateBps=0`、`serviceFeeAmount="¥0.00"`、`finalAmount == paymentAmount`。
- 订单级：`paymentServiceFee="¥0.00"`、`invoiceFeeAmount="¥0"`、`invoiceFeeRateBps=0`。
- 只有 `alipay_quick` / `wechat_quick` 才 `feeRateBps=150`、`feeBearer=user`：
  ¥100 → `serviceFeeAmount="¥1.50"`、`finalAmount="¥101.50"`；¥1000 → `"¥15.00"` / `"¥1015"`（精确线性）。
  拿 1.5% 去解释 `alipay_qr` 的差额是常见误判——那是另一个 method 档。

## 6. 幂等性限制（重要，别误读 400）

- 在支付窗口内应可对同一单重复取 `fiat-intent` 比较 `paymentAmount`；超出 30 分钟后不成立。
- 实测：3 笔自有单各 3 轮共 9 发，**9/9 HTTP 400 `INVALID_INPUT`「该订单当前不能选择付款方式。」**。
  三单 `createdAt` 为服务端 05:12~05:13（UTC+8）、`paymentExpireAt` 05:42~05:43，取样时已过窗。
- 结论：同单同 payableAmount 的幂等性**未闭环**；这不是风控拦截。若要验证，建单后立刻在窗口内连打。

## 7. 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 400 `INVALID_INPUT`「该订单当前不能选择付款方式。」 | 超过 30 分钟支付窗口（最常见），重新建单后立即取样；不要判成风控 |
| 401 / 403 | `X-Site-Assertion` 过期（600s）或缺 `X-Site-Host` / `Origin` |
| 000 / 超时 | 走了本机代理，加 `--noproxy '*'` |
| `payableAmount == paymentAmount` | 该单未命中随机尾数，属正常概率；多建几单，勿据此判「无缺陷」 |
| 看到 1.5% 手续费 | 那是 `alipay_quick`/`wechat_quick` 档，与 `alipay_qr` 的差额无关 |
| 想用同一单连打 | 必须建单后 30 分钟内；超窗只会拿到 400 |

## 8. 能力边界

- 未真实支付、未扫码；**不主张**资金损失或可放大性。
- 仅 `alipay_qr`（`paymentChannel=alipay_personal`、`paymentProvider=personal_code`）档实测；该档是静态个人收款码，二维码载荷只有账户标识、不含金额/订单号，人工到账对账需要尾数区分，故「随机尾数」在业务上自洽。
- 结论只覆盖「金额口径/披露」：支付金额与应付金额不一致且无费用字段披露，severity=low。