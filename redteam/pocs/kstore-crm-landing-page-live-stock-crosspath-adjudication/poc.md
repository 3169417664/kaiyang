# KStore CRM landing-page 子路由库存口径裁决（prod 71 / stage 85 个 LIVE 变体）

## 零凭据可读「在售」库存与未上架 SKU，但购买路由不消费该库存 ⇒ 不是获卡通道

### 一、一句话结论

`GET /v1/stores/{storeSlug}/landing-pages/{pageSlug}/products` 零凭据返回该活动页的完整商品/变体对象，其中含
`isActive=true & stock>0 & sellingPrice>0` 的 LIVE 变体：**prod 71 条（分布在 21 个页面）、stage 85 条（33 个页面，最低 sellingPrice=1.008）**。
同一接口还暴露主目录 `/products` **完全不可寻址**的商品定义：prod 16 个 productID / 35 个 variantID，stage 4 个 productID。

该库存是**与读路径/数据副本绑定的稳定单态**：同一 URL 串行 12 轮响应逐字节一致
（200 / 132950B / md5 f864c09b0c / stock 恒 [10000]），不是历史记录的「0↔10000 随机抖动」。
跨页也一致：同一 variantID 在多页出现时 stock 相同（18 个变体在多页均为 10000）。

但前端商品详情实际调用的购买路由
`GET /v1/stores/{storeSlug}/products-by-slug?productSlug=<slug>` **不消费该库存**：
11/15 返回 404 `RECORD_NOT_FOUND`，另 4/15 返回 200 但 `variants[].stock` 全为 0。
⇒ 无法据此下单/兑换，未取得券码/卡号/订单。
本条是「内部库存/定价/未上架 SKU 的零凭据读取面」+ 一次库存口径裁决，**不是**获卡通道，定 medium。

### 二、与既有条目的关系（先看这里，别重复造轮子）

- **kb#1133**（stage 三读接口全量枚举）：同一 `landing-pages/{pageSlug}/products` 端点，但其结论
  「40 个变体 stock 全 0、无可售变体」是**单次快照**；本条以 12 轮采样 + 全页聚合推翻（stage 实际 85 个 LIVE 变体）。
  **该字段结论以本条为准；kb#1133 的「全库无货」应视为历史快照。**
- **kb#1276**（prod 主目录 `/products` 169 商品 / 719 变体）：主目录侧 `stock>0 = 0/719` 仍成立；
  本条证明 landing-page 子路由是**另一数据源**，不能用主目录结论否定子路由，反之亦然。
- **kb#838 / #1030 / #989**：单页成本/毛利字段与 PRIVATE/详情授权不一致。本条只补「库存状态 + 未上架 SKU + 购买层裁决」。
- **kb#1065**（products-by-slug 单商品直取）：本条用同一路由做**第三方裁决**，结论是购买层不认子路由库存。

### 三、前置条件

1. 零账号 / 零 Cookie / 零 Authorization（一个都不带）。
2. 仅需请求头 `storeId: <store-slug>`（前端 chunk 硬编码的公共值，实测不参与鉴权）。
3. **必须直连绕本机 mitmproxy**：`curl --noproxy '*'` 或 python `urllib.request.build_opener(ProxyHandler({}))`。
   走代理会超时或静默改写响应，是本类目标最常见的假阴性来源。
4. `{pageSlug}` 必须真实存在，从 `GET /v1/stores/{slug}/landing-pages?limit=100` 的 `slug` 字段取，不要猜。
5. `{storeSlug}` 必须是真实 slug（如 `kstore-global`）；数字 id / 随机串 → 404 或空集。
6. 只读 GET。同主机写路由（PUT/POST `/v1/stores/{storeId}/products` 与 landing-pages）被前置全局
   Bearer 中间件挡住（kb#1271），不要尝试用 `storeId` 头绕写面。

### 四、复现步骤（真实请求 / 真实回显）

```bash
B=https://prod-platform-<brand>-crm.<domain>     # stage 换 stage-platform-<brand>-crm.<domain>
S=<store-slug>                                   # 例：kstore-global
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(--noproxy '*' -sS -m 30 -A "$UA")
```

#### 步骤 0 —— 活动页列表（拿真实 pageSlug，排除「猜 slug 猜错」）

```bash
curl "${C[@]}" -H "storeId: $S" "$B/v1/stores/$S/landing-pages?limit=100" -o lp.json \
  -w '%{http_code} %{size_download}\n'
# 期望 200；storeLandingPages[].slug 即 {pageSlug}
```

#### 步骤 1 —— 单页商品与库存（主判据 A）

```http
GET /v1/stores/{storeSlug}/landing-pages/{pageSlug}/products?limit=200 HTTP/2
Host: <crm-backend-host>
storeId: <store-slug>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) ...
（无 Cookie / 无 Authorization）
```

```bash
curl "${C[@]}" -H "storeId: $S" \
  "$B/v1/stores/$S/landing-pages/$PG/products?limit=200" -o "lp_products/$PG.json" \
  -w '%{http_code} %{size_download}\n'
```

实测（prod，`PG=ccreferral-430154f68d60f7a20243ec624d8ecea5`）：

```
HTTP/2 200
content-length: 132950
{ ... "productID":"PROD-7932f415-b477-41f3","isActive":true,
  "variants":[{"variantID":"VAR-...","stock":10000,"sellingPrice":71.25,
               "isActive":true,"isIncluded":true,"isSelected":true, ...}] ... }
```

即 6 个商品、`variants[].stock=[10000]×6`、`sellingPrice` 含 71.25 与 1786、`isActive=true`。

#### 步骤 2 —— 全量聚合 LIVE 变体（主判据 B）

```python
import json, glob, collections

live = []
cells = 0
for f in glob.glob('lp_products/*.json'):
    try:
        a = json.load(open(f))
    except Exception:
        continue
    if isinstance(a, dict):
        a = a.get('products') or []
    for p in (a if isinstance(a, list) else []):
        for v in (p.get('variants') or []):
            cells += 1
            if p.get('isActive') is True and (v.get('stock') or 0) > 0 and (v.get('sellingPrice') or 0) > 0:
                live.append((p.get('slug'), v.get('variantID'), v.get('stock'), v.get('sellingPrice')))

print('cells', cells)
print('LIVE', len(live), 'pages', len({x[0] for x in live}))
print('stock dist', collections.Counter(x[2] for x in live))
print('cheapest', sorted(live, key=lambda x: x[3])[:5])
```

实测：

- prod：32 个 200 页面 → 143 个 (page,product,variant) 单元格，**LIVE 71 条 / 21 页**；
  isActive=true 组的 stock 取值以 10000 为主（10000×53、10×8、20000×6、110×2、11×1），另 12 条 stock=0；
  最便宜样本 `stock=10000 / sellingPrice=71.25`（PUBLIC / REFERRAL_LANDING_PAGE）。
- stage：39 个 landing-page → 103 个单元格，**LIVE 85 条 / 33 页**；
  含 `stock=10000 / sellingPrice=1.008`（PUBLIC）、`stock=9849 / sellingPrice=1.953` 等样本。

#### 步骤 3 —— 稳定性：12 轮串行落 md5（必做，推翻「随机抖动」）

```bash
for i in $(seq 1 12); do
  curl "${C[@]}" -H "storeId: $S" \
    "$B/v1/stores/$S/landing-pages/$PG/products?limit=200" -o "r_$i.json" \
    -w '%{http_code} %{size_download} '
  md5sum "r_$i.json" | cut -c1-10
  sleep 0.35
done | sort | uniq -c
```

实测 3 个 URL × 12 轮，每个 URL 的 unique_signature 均为 1：

| 页面 | 12 轮签名 |
|---|---|
| ccreferral-430154f6… | (200, 132950, md5 f864c09b0c, isActive=True, stock [10000], sp [1786]) ×12 |
| ipl | (200, 154626, md5 139501d051, isActive=False, stock [10000], sp [500]) ×12 |
| ccreferral-9f8a1d6c… | (200, 31253, md5 287088097b, isActive=False, stock [10000], sp [500]) ×12 |

跨页一致性：无一变体在不同页出现不同 stock；18 个变体在多页均为 stock=10000。
⇒ 该字段与读路径/数据副本绑定，是**稳定单态**，不是 `0↔10000` 随机。

#### 步骤 4 —— 主目录对照（证明两条读路径数据源不同）

```bash
curl "${C[@]}" -H "storeId: $S" "$B/v1/stores/$S/products?limit=100" -o main1.json \
  -w '%{http_code} %{size_download}\n'
# 实测 200 / 905035B / 100 商品 / 333 变体 / stock>0=0
# pagination.hasMore=true，追 nextCursor 得第 2 页 69 商品/386 变体 ⇒ 合计 169 商品 / 719 变体，stock 全 0
```

#### 步骤 5 —— storeId 头矩阵（证明头是分页游标起点选择器，不是独立分片）

对主目录 `GET /v1/stores/$S/products?limit=100` 依次使用 13 种 storeId 头值：
不带头 / 空值 / `kstore-global` / `ht-kstore-india` / `times-now-kstore-india` / `x` / `0` /
`zz-9f3a-uuid-0000` / 已知 productID / 已知 variantID / `CAT-<id>` / nextCursor 原串 / 带尾空格值。
每种头值沿 `nextCursor` 翻到底取 productID+variantID 并集。

实测：并集恒为 **169 商品 / 719 变体、新增 0**，并集内 `stock>0 = 0/719`；
`ht-kstore-india` 首页 69 条 942028B 与 `kstore-global` 头第 2 页同长同内容。
⇒ 头值只决定游标起点，不是横向分片，别把「换头」当扩面。

#### 步骤 6 —— 购买层第三方裁决（关键：决定是否算获卡通道）

```bash
for slug in kstore-season-pass zepto blinkit swiggy-money reliance-digital-e-gift-voucher \
            enkash-rupay-gift-e-card bikanervala-egift-card zee5-fifa mcdonalds-e-gift-card \
            healthkart-e-gift-voucher barbeque-nation rewarble-chatgpt-global book-my-show \
            ola-cabs ovenstory; do
  printf '%-42s ' "$slug"
  curl "${C[@]}" -H "storeId: $S" \
    "$B/v1/stores/$S/products-by-slug?productSlug=$slug" -o "pbs_$slug.json" \
    -w '%{http_code} %{size_download} '
  python3 -c "
import json
d=json.load(open('pbs_$slug.json'))
print('stock=',[v.get('stock') for v in (d.get('variants') or [])])
" 2>/dev/null || echo 'RECORD_NOT_FOUND'
done
```

实测：

- **11/15 → 404 / 110B**：
  `{"error":"Resou…not found","errCode":"RECORD_NOT_FOUND","requestId":"..."}`
  正是 landing-page 上显示 `stock=10000` 的那批：kstore-season-pass / zepto / blinkit / swiggy-money /
  reliance-digital-e-gift-voucher / enkash-rupay-gift-e-card / bikanervala-egift-card / zee5-fifa /
  mcdonalds-e-gift-card / healthkart-e-gift-voucher / barbeque-nation。
- **4/15 → 200 但 variants[].stock 全 0**：
  rewarble-chatgpt-global [0×6, sp 25~500]、book-my-show [0×6, 194~960]、
  ola-cabs [0×4, 100~980]、ovenstory [0×5, 100~9500]。

⇒ 前端购买详情实际走的是 products-by-slug，它不读 landing-page 子路由的库存；本条不构成下单/兑换入口。

#### 步骤 7 —— 未上架 SKU 差集（情报面增量）

```bash
# 主目录并集 union_prod.json（169 商品 / 719 变体）与 landing-page 聚合结果做差集
# prod：16 个 productID / 35 个 variantID 不在主目录内
# stage：4 个 productID 不在其主目录 91 个内（PROD-2b16415b… / PROD-39c814cd… / PROD-91b0cd07… / PROD-a8e49879…）
```

prod 差集 slug 覆盖：blinkit / swiggy-money / zepto / barbeque-nation / bikanervala-egift-card /
mcdonalds-e-gift-card / healthkart-e-gift-voucher / zee5-fifa / reliance-digital-e-gift-voucher /
enkash-rupay-gift-e-card / kstore-season-pass / ola-cabs / book-my-show / ovenstory / rewarble-chatgpt-global 等。
这些商品含 `denomination`、成本、毛利、平台佣金、cohort 折扣等内部字段，但主目录 `/products` 完全寻址不到。

### 五、判据表

| 观测 | 含义 |
|---|---|
| 零 Cookie/零 Authorization，仅 `storeId` 头 → `200` 且含 `costPrice`/`kstoreMargin`/`cohortDiscounts` | landing-page 子路由路由级鉴权缺失（内部定价/库存明文） |
| `isActive=true & stock>0 & sellingPrice>0` 变体成规模（prod 71 / stage 85） | 「在售」库存非预期可读；且 seller 价格下界低至 1.008（stage） |
| 同 URL 12/12 轮 bytes/md5 完全一致；跨页同变体 stock 一致 | 库存是稳定单态，不是随机抖动（修正历史结论） |
| 主目录 `/products?limit=100` 同批数据 `stock` 全 0、`hasMore=true` 追到 169/719 | 两条读路径数据源不同，主目录快照不能代表子路由可售性 |
| 13 种 `storeId` 头值翻到底并集恒为 169/719、新增 0 | 该头只是分页游标起点选择器，不是独立分片（别把它当第二个枚举面） |
| `products-by-slug` 对 11 个 slug → `404 RECORD_NOT_FOUND`；4 个 → 200 但 stock 全 0 | **购买层不消费该库存 ⇒ 获卡通道不成立**（本条核心负面收口） |
| landing-page 出现 16(prod)/4(stage) 个主目录不可寻址的 productID | 未上架/未发布 SKU 定义与成本结构泄露 |

### 六、影响与边界（别夸大）

已证实：

- 零凭据读取 prod 71 / stage 85 个明确标为 `isActive=true & stock>0 & sellingPrice>0` 的变体
  （含 PUBLIC 活动页），以及 16(prod)/4(stage) 个主目录完全不可寻址的商品定义；
- 内部字段与业务口径：`stock`、`sellingPrice`、`denomination`、成本/毛利/佣金、`cohortDiscounts`；
- 库存字段的稳定性结论（12/12 单态）与跨路径口径分裂（主目录全 0 vs 子路由 10000）。

未证实（不要写进报告）：

- **无法下单或兑换**：前端购买路由 `products-by-slug` 对上述商品一律 404 或 stock=0；
- 未取得券码 / 卡号 / 礼品卡 PIN / 订单号 / 任何 session；
- `storeId` 头不能扩出其它分片（13 值矩阵新增 0）；
- 写面不可用（PUT/POST 被前置 Bearer 挡住，kb#1271）。

⇒ 定 **medium**：内部库存/定价/未上架 SKU 的非预期读取面扩大（零凭据、仅前端硬编码 storeId 头），
且推翻「全库无货」既有判断；未升级为 critical，因为购买路径不消费该库存。

### 七、失败时的常见原因

1. **走本机/平台代理** → 超时、TLS EOF 或响应被改写。必须 `--noproxy '*'` / `ProxyHandler({})`。
   本条全部数据都要求直连，这是第一假阴性来源。
2. **只打主目录 `/products` 看到 stock=0 就判「全库无货」** → 两条读路径数据源不同，正是历史误判来源。
3. **只采一次就下结论** → 必须 ≥12 轮串行落 md5，才能区分「稳定单态」与「随机抖动」。
4. **pageSlug 猜错** → 404 或前端 SPA 兜底；必须先调 landing-pages 列表取真实 slug。
5. **把 landing-page 的 stock 当作可下单能力** → 必须用 `products-by-slug` 做第三方裁决；
   子路由有货 ≠ 购买层有货。
6. **用 stage 的旧 40 变体结论否定 prod**（或反之）→ 环境与快照都不同，跨环境不可互证。
7. **storeId 传数字 id / 随机串** → 404 或空集；必须真实 slug。
8. **TLS `unexpected eof while reading`** → 出口抖动，重试即 200，不作判据。

### 八、证伪条件

- ① `products-by-slug` 对上述 11 个 slug 由 404 变为 200 且返回 `stock>0` → 「购买层无货」结论推翻，
  应升级为「可下单前状态」并立即转获卡链路验证；
- ② `landing-pages/{slug}/products` 在 12 轮以上采样中出现 `stock` 翻转为 0（与本条 12/12 单态相反）
  → 「稳定单态」结论推翻，回落为抖动词条；
- ③ 主目录 `/products` 出现 `stock>0` → 与本文口径分裂的判据失效，需重新归因；
- ④ `storeId` 头被加上校验（返回 401/403）→ 该读取面收口；
- ⑤ 响应中 `costPrice` / `kstoreMargin` / `cohortDiscounts` 字段消失（只剩 sellingPrice/mrp）→ 已修复。

### 九、落盘产物（复核顺序）

任务目录 `/root/artex/data/tasks/189/i62377/`：

- `probe1_matrix.json`（storeId 13 值矩阵）
- `union_prod.json`（169 商品 / 719 变体并集）、`union_stage.json`（91 商品）
- `lp_raw.json`（活动页列表）、`lp_cross.json`（跨页一致性）
- `lp_products_prod.json` / `lp_products_stage.json`（逐页商品）
- `prod_new_products.json`（未上架 SKU 差集）
- `pbs_cross.json`（products-by-slug 仲裁）
- `crosstab.json`（口径交叉表）、`stability.json`（12 轮稳定性）

复核顺序：单页判据 → 全量 LIVE 聚合 → 12 轮 md5 → 主目录对照 → storeId 矩阵 → products-by-slug 裁决 → 差集。
全程只读、只 GET；不写、不删、不改任何业务对象。