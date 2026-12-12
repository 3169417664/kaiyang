# buycard.vip 两条加车入口的面额标签校验策略不一致

## 结论一句话
同一商品（`product_id=9746`，加拿大 eSIM）的匿名加车有两条入口，对客户端提交的面额标签**校验策略不同**：

| 入口 | 请求 | 对 `denomination_label` 的处理 |
|---|---|---|
| AJAX | `POST /wp-admin/admin-ajax.php` `action=buycard_vp_quick_add` | **完全忽略**，只读 `denomination` 数值 |
| 商品页表单 | `POST /product/esim-data-plan-canada/`（multipart，`add-to-cart=9746`） | **成对校验** (face,label)，错配则静默丢弃 |

低 face 配高档 label 在 quick_add 上照样加车成功，但购物车仍落到该 face 对应的最低档；商品页表单同错配则连购物车 cookie 都不下发。

**该差异不产生任何价格收益**：两条入口最终都按 `product_id` 作用域的本地面额表定价，quick_add 对表外面额同样拒绝。它的价值是「label 不参与 quick_add 定价/发卡」的边界证据 —— **「用高档 label 换高价卡」这条路线已证否**，别重复投入。

本轮未提交 checkout，未测结账侧是否按 label 出卡；故不主张可利用。

## 前置条件
- 匿名会话即可：无账号、无 Cookie、无 Turnstile。
- nonce 有两个来源，别混用：
  - quick_add 用商品页内联 JS 的 `buycardVP.nonce`（本轮实测值 `eb9b10b0c7`，多轮不变，仍建议现取）；
  - 商品页表单用隐藏字段 `buycard_vp_nonce`（本轮实测 `fe186afa5f`）。
- 出口必须能拿到干净 200：每批先跑阳性对照
  `GET /wp-links-opml.php` → `200 / 186B`；返回 403 "Attention Required" 就换出口，本批样本作废。
- 路径形态：该站 `/wp-json/...` 被 Cloudflare 打 520，**必须**用 `/?x=1&rest_route=/...`。
- 串行、间隔 ≥4s；每个用例用独立 cookie jar，避免数量/面额累加覆盖。

## Step 1 基线：quick_add 按 face 落到对应档
```http
POST https://buycard.vip/wp-admin/admin-ajax.php
Content-Type: application/x-www-form-urlencoded

action=buycard_vp_quick_add&nonce=eb9b10b0c7&product_id=9746
&denomination=55.9&denomination_label=20+GB+30+days+Canada&quantity=1&buy_now=0
```
→ `200 / 85B`
```json
{"success":true,"data":{"message":"Added to cart!","cart_count":1}}
```
读车：
```http
GET https://buycard.vip/?rest_route=/wc/store/v1/cart
```
→ `items_count=1`、`totals.total_price=2999`（$29.99）、`item_data[key=Plan].value="20 GB · 30 days"`。

## Step 2 主判据：低 face + 高档 label → label 被静默忽略
```http
POST https://buycard.vip/wp-admin/admin-ajax.php
action=buycard_vp_quick_add&nonce=eb9b10b0c7&product_id=9746
&denomination=5&denomination_label=20+GB+30+days+Canada&quantity=1&buy_now=0
```
→ 仍 `200 / 85B` `success=true`，但购物车变成：
```
items=1  total=349  item_data[key=Plan].value="1 GB · 7 days"
```
即 **face=5 就是 1 GB·7 天 / $3.49**，客户端那个 "20 GB 30 days Canada" 完全没生效。

交叉对照（证明 label 连"影响一下"都做不到）：
- `face=5` + 跨商品标签 `20 GB 30 days Israel` → 同样 1 GB·7 days / 349；
- `face=55.9` + `20 GB 30 days Israel` → 仍是 20 GB·30 days / 2999。

## Step 3 对照：商品页表单对 (face,label) 成对校验
```http
POST https://buycard.vip/product/esim-data-plan-canada/
Content-Type: multipart/form-data

add-to-cart=9746
quantity=1
buycard_vp_nonce=fe186afa5f
_wp_http_referer=/product/esim-data-plan-canada/
buycard_denomination=5
buycard_denomination_label=20 GB 30 days Canada
```
→ `200`，但响应**没有** `Set-Cookie: woocommerce_items_in_cart`；随后
`GET /?rest_route=/wc/store/v1/cart` → `items=0, total=0`（整单被丢）。

同表单的正确对 `(55.9, 20 GB 30 days Canada)` → `woocommerce_items_in_cart=1`、`total=2999`，
说明表单**确实**在校验两者配对，而不是简单报错。

`face=55.9` + `Israel` 标签同样被表单拒绝。

## Step 4 局部性：quick_add 仍然强校验 face
```http
POST /wp-admin/admin-ajax.php
action=buycard_vp_quick_add&nonce=eb9b10b0c7&product_id=9746
&denomination=5.5&denomination_label=20+GB+30+days+Canada&quantity=1&buy_now=0
```
→ `200 / 99B`
```json
{"success":false,"data":{"message":"Invalid denomination selected. Please choose a valid amount."}}
```
`face=2.3`（存在于其他商品的面额表）→ 同样拒绝。

**含义**：面额表按 `product_id` 作用域校验，label 不是绕到其他商品/其他档位的路径。

## 判据（两条同时成立才算成立）
1. quick_add 提交 `低 face + 高档 label` 后，购物车 `item_data[key=Plan]` 仍是最低档、`totals.total_price` 仍是该档价；
2. 商品页表单提交同一错配后无 `woocommerce_items_in_cart`、`GET .../cart` 为 `items=0`。

## 影响边界与证伪条件
- 无低价/零元收益：两条入口最后都按 face 查本商品面额表，face=5 只得到 $3.49 档，拿不到 $29.99 档。
- 本轮 0 个 `order_id`、0 张卡码，未进入 checkout，故对"结账/发卡是否按 label"不作结论。
- 证伪条件（出现任一即本结论不成立）：
  1. quick_add 低 face + 高档 label 重放后，cart `item_data.Plan` 变成高档或 `total` 变成该档价；
  2. 商品页表单同错配重放后出现 `items_in_cart=1`。

## 失败排查
- `403 Attention Required` → 出口被 CF 拦，换出口，样本作废；先跑 `/wp-links-opml.php` 200/186B 阳性对照。
- `99B` 的 `Invalid denomination selected` → 该 face 不在本商品面额表，不是 nonce 问题；先拿 `/buycard-vp/v1/products/9746` 确认档位表。
- `/{wp-json}/...` 520 → 必须改 `/?x=1&rest_route=/...`。
- 复用同一 jar 连续加车 → 数量/面额累加或覆盖，判据失真；**每个用例独立 jar**。
- 商品页表单没有 `items_in_cart` 是**预期结果**（成对校验拒绝），别误判为请求失败。