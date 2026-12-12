# POST /api/orders 无租户上下文（省略 X-Site-Host）档：±¥1 量级随机计价抖动 + ≥¥1000 阈值归零 + 强制绑定个人收款码

## 0. 纠偏声明（先读）

本条是既有条目「省略 X-Site-Host 时 paymentAmount 恰为 payableAmount 的 7%」的**归因纠正**，不是新增利用点。

- **不存在 7% 费率**。同一应付 ¥1 的 nohost 单，20 样本里出现过 6 个不同实付值：`0.07 / 0.44 / 0.58 / 0.69 / 0.78 / 0.79`。恒定费率假设直接排除。
- 差额非单调、绝对额有界（实测 0.07~1.64），唯一与全部样本相容的模型是：**每单生成的 ±¥1 量级随机小额调整（可正可负），≥¥1000 归零**。
- 与 fiat-intent（alipay_qr）档的 ≤¥1 随机尾数结论一致，可互相印证：那条走 `POST /api/orders/{orderNo}/fiat-intent`，本条走**建单面** `POST /api/orders`。

## 1. 前置条件

- 零账号 / 零 Cookie / 零 Authorization：**完全不带** `X-Site-Host` 即进无租户分支，直接 201 建单。
- `SKU-CUSTOM` 支持 `customAmount`（固定 SKU 会忽略该字段，必须用 SKU-CUSTOM）。
- `curl --noproxy '*'` 直连（走记录型/mitm 代理会改写响应或 TLS EOF）。
- 每源 IP 成功建单后约 30 分钟频控；本机直连打满后换出口（如本地 mihomo `127.0.0.1:17890`）。
- 纪律：只用自建邮箱 + marker 型 `customNote`，不支付、不扫码、不消耗真实库存。

## 2. 复现（建单 + 读回）

```bash
API='https://api.<平台域>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
TS=$(date +%s)

# ① 无租户分支（完全省略 X-Site-Host）
curl -sS --noproxy '*' -A "$UA" -X POST "$API/api/orders" \
  -H 'Content-Type: application/json' -d "{
  \"email\":\"probe${TS}@gmail.com\",\"password\":\"<6位数字>\",
  \"sku\":\"SKU-CUSTOM\",\"customAmount\":\"100\",
  \"customNote\":\"probe-marker-nohost-c100\",\"device\":\"pc\",\"locale\":\"zh-CN\",
  \"idempotencyKey\":\"probe-c100-${TS}\"
}" -w '\n[%{http_code} %{size_download}B]\n'
# 201 → 记下 orderNo / lookupToken

# ② 读回复核（不付款）
curl -sS --noproxy '*' "$API/api/orders/<orderNo>" \
  -H 'X-Site-Host: <品牌站域名>' -H 'X-Site-Assertion: <fresh assertion>' \
  -H 'X-Order-Lookup-Token: <lookupToken>' -w '\n[%{http_code} %{size_download}B]\n'
```

重点读：`payableAmount` / `paymentAmount` / `paymentChannel` / `paymentCodeId` / `requestHost` / `invoiceFeeRateBps` / `highAmountPayment`。

## 3. 判据：函数形状标定（四类模型排除法）

至少取 6 档金额（建议 ¥1 / ¥100 / ¥109 / ¥139 / ¥1000 / ¥50000），并且**同一金额要看多单**：

| 假设 | 数学特征 | 实测 | 结论 |
|---|---|---|---|
| 固定费率（7%） | 比率恒定 | 同一 ¥1 出现 0.07/0.44/0.58/0.69/0.78/0.79 六个值 | 排除 |
| 固定减免 | 绝对差恒定 | ¥100 差 0.48、¥1 差 0.07、¥109 差 0.38~1.64 | 排除 |
| 分段函数/阈值封顶 | 段内恒定、段间跳变 | ¥50000 精确等额但切 highAmountPayment | 排除 |
| **±¥1 量级随机抖动，≥¥1000 归零** | 绝对差有界、非单调、可正可负 | 全部样本落在 0.07~1.64 且无规律 | **吻合** |

判读要点：
1. 必须同时看绝对差和比率，只看 ¥1→¥0.07 的 -93% 会误判成「7% 折扣」。
2. 必须做同额重复样本；单点巧合是本类误报的最大来源。
3. 抖动在建单瞬间固化：建单 201 的 `paymentAmount` 与后续 `GET /api/orders/{orderNo}` 读回逐字段一致，不是展示层计算。

## 4. 大额阈值规则（≥¥1000）

`customAmount=50000` 的 nohost 单返回：

```json
"payableAmount":"¥50000","paymentAmount":"¥50000","paymentChannel":null,"paymentCodeId":null,
"highAmountPayment":{"thresholdCents":100000,"baseCents":5000000,"hidePersonalCode":true,"waiveCustomerFee":true}
```

`operationLogs[0]` 原文：「冻结大额支付规则：商品金额 ¥50000，超过门槛 ¥1000；隐藏个人码：是；人民币在线支付免客户服务费：是」。
⇒ **降级不可放大到任意金额**：过 ¥1000 门槛后零折让、且不分配任何收款码。

## 5. 唯一稳定的分支差异：收款码分配

| 分支 | paymentChannel | paymentCodeId | 金额 |
|---|---|---|---|
| 省略 X-Site-Host | `alipay_personal`（必分配） | 非空，形如 `code-<13位>-<6位>` | 随机抖动 |
| 带 X-Site-Host + assertion | `null`（不分配） | null | 精确等额 |

即：无租户上下文时服务端**强制绑定真实个人收款码**（静态码，不含金额，只能靠尾数人工对账）——这是真实缺陷的另一半。

## 6. 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 金额字段不变 | 用了固定 SKU（如 SKU-WARRANTY），`customAmount` 被忽略；必须 SKU-CUSTOM |
| 421/429 | 建单频控（每源 IP 30 分钟）；换自建邮箱/换出口，不要连发 |
| 401/403 | 带了 `X-Site-Host` 但 assertion 过期（600s）；无租户分支应完全不带头 |
| 走代理后字段缺失 | 响应被改写/TLS EOF；`--noproxy '*'` 重放 |
| 只有一单 | 单点无法区分费率与抖动；必须 ≥6 档 × 多单 |

## 7. 边界

- 只证明**建单响应的计价不确定 + 无租户分支强制绑定个人收款码**；未支付、未扫码，不主张平台按抖动后金额记账，也不主张可放大为资金损失。
- 抖动方向不可控（有正有负）、绝对值有界，**不构成资金套利通路**。
- `paymentCodeId` 随订单/通道轮换，不要当固定值写死。
- 真实缺陷定级 medium：服务端计价不确定性 + 账单金额与标价不符导致对账混乱；无资金套利。