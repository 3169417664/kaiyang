# prod CRM GET /v1/stores/{storeId}/products：自填 storeId 请求头即租户凭据，零凭据分页拖全量内部定价目录

## 一、一句话结论

生产 CRM 后端（`prod-platform-<brand>-crm.<domain>`）的店铺**主目录**读接口
`GET /v1/stores/{storeSlug}/products` 只把客户端自填的请求头 `storeId` 当作租户上下文，
**不校验任何身份**（无 Cookie、无 Authorization、无 token）：

- 按 `limit=100` + `nextCursor` 两页即可拖下**全量 169 个商品 / 719 个变体**；
- 每个变体明文含 `costPrice`（进货成本）、`costMargin`、`kstoreMargin`（平台毛利，可为负）、
  `cccCommissionPercentage` / `cccCommissionAmount`、`platformFeePercentage`、
  `cohortDiscounts{discountPercentage}` 与内部 cohort ObjectId、`userPurchaseLimits` 周度限额、
  `stock`、`denomination{amount,currency}`；
- 商品级还带 `categories(CAT-*)`、`countryAvailability`、`brandConsentConfig`、
  `redemptionInstructions`、`redemptionURL`、`termsAndConditions`、`creativeFoundryDesignId`、
  `attachments(S3 URL)`。

关键判据不是「200 有数据」，而是**同一 URL 不带 `storeId` 头与带头返回体积显著不同**
（prod 522530B → 905035B；stage 371215B → 467068B），证明该头被服务端真实消费为租户凭据，
而非前端公共装饰头。

**负面收口（同样重要）**：719 个变体在 25+20 轮采样中 `stock` 恒为 `0`，
未取得券码 / 卡号 / 订单 / 会话 ⇒ 本条只是**内部商业情报泄露 + 鉴权设计缺陷**（medium），
**不能**作为下单/兑换/获卡通道。

## 二、与既有条目的关系（先看这里，别重复造轮子）

- **kb#838**：prod 的 `/v1/stores/{slug}/configs` + `/landing-pages/{slug}/products`
  （店铺分成/版税/兑换率 + 单活动页 SKU 成本，头是 `Source: website`）。
  本条入口是**主目录 `/products`**，头是 `storeId`，且给出「头即租户凭据」的 A/B 判据 + 全量分页口径。
- **kb#1133**：stage 的 landing-pages / categories / S3 三读接口，聚合 23 商品 40 变体，
  并记录 **stage 的 `/products` 恒为空集（62B）**。本条是 **prod 的 `/products` 满载 169/719**
  —— 这正是 host 级实现分裂：**不要用 stage 的空集结论否定 prod 的主目录**，反之亦然。
- **kb#989 / #1030**：landing-pages 列表/详情的 visibility=PRIVATE 授权不一致（prod/stage）。
  本条不涉及 landing-pages 子树。
- **kb#1065**：stage `products-by-slug` 单商品直取。本条是 prod 主目录批量分页。
- **kb#1271（negative）**：同主机 PUT/POST 写路由被前置全局 Bearer 中间件挡住。
  本条是其读面的对照基线之一：**读面 carve-out 存在，写面仍被挡**，别把读面结论外推到写操作。

## 三、前置条件

1. 零账号、零 Cookie、零 Authorization / Bearer / token（请求里一个都不带）。
2. 仅需请求头 `storeId: <store-slug>`，值可自填（真实 slug，如 `kstore-global`）。
3. `{storeSlug}` 必须是真实存在且目录非空的 store slug；数字 id / 随机串 → 404 或空集。
4. **必须绕本机代理直连**：`curl --noproxy '*'`；
   python 用 `urllib.request.build_opener(ProxyHandler({}))` 或 `requests(trust_env=False)`。
   本机 mitmproxy 会静默改写响应，是本类目标最常见的**假阴性来源**。
5. 环境判定：本形态在 **prod** 成立；stage 同路径通常返回空集（62B），
   但 stage 在 landing-pages 子树上有另一套泄露面（见 kb#1133）。
6. 只发 `GET`。同主机写路由（PUT/POST `/v1/stores/{storeId}/products`）被全局 Bearer 中间件挡住（kb#1271），
   不要尝试用 `storeId` 头绕过写面。

## 四、复现步骤（真实请求 / 真实回显）

```bash
B=https://prod-platform-<brand>-crm.<domain>     # 生产 CRM 后端
S=<store-slug>                                    # 如 kstore-global
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(--noproxy '*' -sS -m 30 -A "$UA")
```

### 步骤 0 —— 基线 A/B：证明 `storeId` 头被真实消费（核心判据）

```bash
curl "${C[@]}" -o /dev/null -w 'no-header  %{http_code} %{size_download}\n' \
  "$B/v1/stores/$S/products?limit=100"
curl "${C[@]}" -H "storeId: $S" -o /dev/null -w 'with-header %{http_code} %{size_download}\n' \
  "$B/v1/stores/$S/products?limit=100"
# 实测 prod：200 / 522530B  →  200 / 905035B
# 实测 stage 同构：200 / 371215B → 200 / 467068B
# 判据：体积显著变大 ⇒ 该头参与租户/数据面选择，是可自填的上下文凭据
```

配套阴性对照（证明不是「全站无鉴权」）：

```bash
curl "${C[@]}" "$B/v1/zz-rand-$RANDOM" -o /dev/null -w '%{http_code} %{size_download}\n'
# 期望 401 / ~103B {"error":"unauthenticated","errCode":"UNAUTHORIZED"}
curl "${C[@]}" "$B/v1/users/b2c/vouchers/my" -i | head -3
# 期望 401 {"error":"Authentication required","errCode":"UNAUTHORIZED"}
```

### 步骤 1 —— 分页拖全量（单页只有 100/169，必须追 nextCursor）

```http
GET /v1/stores/{storeSlug}/products?limit=100 HTTP/2
Host: <prod-crm-backend-host>
storeId: <store-slug>
Accept: application/json
（无 Cookie / 无 Authorization）
```

第 1 页实测：`200 / 905035B / 100 商品 / 333 变体`，
`pagination={"hasMore":true,"nextCursor":"9999__2026-02-22T05:38:33.996Z__699a965998f002221ea32b8d"}`

```http
GET /v1/stores/{storeSlug}/products?limit=100&nextCursor=9999__2026-02-22T05:38:33.996Z__699a965998f002221ea32b8d HTTP/2
Host: <prod-crm-backend-host>
storeId: <store-slug>
```

第 2 页实测：`200 / 69 商品 / 386 变体 / hasMore=false`
⇒ 两页按 `productID` / `variantID` 去重 = **169 distinct productID / 169 distinct slug / 719 个变体**，
`storeID` 全部为 `<store-slug>`。

完整抓取脚本：

```python
import json, urllib.request, urllib.parse

BASE = "https://prod-platform-<brand>-crm.<domain>"; SLUG = "<store-slug>"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))   # 禁环境代理

def get(url, with_header=True):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    if with_header:
        req.add_header("storeId", SLUG)
    with opener.open(req, timeout=30) as r:
        return r.status, r.read()

url0 = f"{BASE}/v1/stores/{SLUG}/products?limit=100"
print("baseline", *[f"{s} {len(b)}" for s, b in [get(url0, False)]])
print("header  ", *[f"{s} {len(b)}" for s, b in [get(url0, True)]])

prods, variants, cursor, page = {}, {}, None, 0
while True:
    page += 1
    u = f"{BASE}/v1/stores/{SLUG}/products?limit=100"
    if cursor:
        u += "&nextCursor=" + urllib.parse.quote(cursor, safe="")
    st, body = get(u)
    d = json.loads(body)
    items = d.get("products") or []
    for p in items:
        prods[p.get("productID")] = p.get("slug")
        for v in p.get("variants") or []:
            variants[v.get("variantID")] = v
    pg = d.get("pagination") or {}
    print(f"page {page}: {st} {len(body)}B products={len(items)} hasMore={pg.get('hasMore')}")
    if not pg.get("hasMore"):
        break
    cursor = pg.get("nextCursor")

print("distinct products", len(prods), "distinct variants", len(variants))
print("stock>0", sum(1 for v in variants.values() if (v.get("stock") or 0) > 0))
json.dump({"products": prods, "variants": variants},
          open("prod_products_full.json", "w"), ensure_ascii=False)
```

`nextCursor` 内含 `:`，脚本里用 `urllib.parse.quote(cursor, safe="")` 编码；手工 curl 时原样拼通常也可，
编码后更稳。

### 步骤 2 —— 稳定性采样（排除单次快照 / 随机抖动，必做）

```bash
for i in $(seq 1 25); do
  curl -sS --noproxy '*' -A "$UA" -H "storeId: $S" \
    "$B/v1/stores/$S/products?limit=100" -o "r_$i.json" -w "%{size_download} "
  md5sum "r_$i.json" | cut -c1-10
  sleep 0.3
done | sort | uniq -c
# 实测第 1 页：25/25 全 905035B、md5 前缀恒 fd5fcb0a94…、333 变体、stock>0=0
# 实测第 2 页：20/20 md5 前缀恒 a266313ea7…、386 变体、stock>0=0
# 实测 stage：27 轮 md5 恒 bb9f247144…（467068B / 303 变体）
```

### 步骤 3 —— 字段核对（证明是内部定价，不是公开售价）

```python
import json, collections
d = json.load(open("prod_products_full.json"))
keys = collections.Counter()
for v in d["variants"].values():
    keys.update(v.keys())
for k in ("costPrice","costMargin","kstoreMargin","mrp","sellingPrice",
          "cccCommissionPercentage","cccCommissionAmount","platformFeePercentage",
          "cohortDiscounts","stock","denomination"):
    print(k, keys.get(k, 0))
print("stock", collections.Counter(str(v.get("stock")) for v in d["variants"].values()))
```

实测单变体样本（字段名按回显）：

```json
{
  "costPrice": 1.05,
  "costMargin": 0,
  "kstoreMargin": -0.0053,
  "mrp": 1.05,
  "sellingPrice": 1.05,
  "cccCommissionPercentage": 0.5,
  "cccCommissionAmount": 0.0053,
  "platformFeePercentage": 0,
  "cohortDiscounts": {"cohortIDs": ["<24位ObjectId>"], "discountPercentage": 2},
  "userPurchaseLimits": [
    {"limitType": "COUNT", "maxLimit": 10, "timeWindow": "WEEKLY"},
    {"currency": "USD", "limitType": "VALUE", "maxLimit": 1000, "timeWindow": "WEEKLY"}
  ],
  "stock": 0,
  "denomination": {"amount": 100, "currency": "SGD"}
}
```

商品级额外字段：`categories`（`CAT-*` 内部标识）、`countryAvailability`、`brandConsentConfig`、
`redemptionInstructions`、`redemptionURL`、`termsAndConditions`、`creativeFoundryDesignId`、
`attachments`（S3 URL）。

## 五、判据表

| 观测 | 含义 |
|---|---|
| 同一 URL 不带 `storeId` 头 `200/522530B` vs 带头 `200/905035B` | 该头被服务端消费为租户上下文（可自填），是本条核心判据 |
| 零 Cookie / 零 Authorization 返回 `costPrice`/`kstoreMargin`/`cohortDiscounts` | 内部定价非预期暴露，鉴权设计缺陷成立 |
| `pagination.hasMore=true` + `nextCursor` 可续翻至 `hasMore=false` | 全量可枚举，不是截断样本 |
| 25 轮重放 bytes/md5 恒定 | 数据面稳定可复现，排除单次快照/随机抖动 |
| `/v1/zz-rand-*` → `401/103B`、`/v1/users/b2c/vouchers/my` → `401` | 主机有全局门，缺陷定位到该 store 读路由子树，不是全站放开 |
| 未带 `storeId` 头也返回 200（较小集合） | 路由本身不强制鉴权；头只做租户选择，因此**不能**把「无头 200」误判成「无需验证即可读全量」 |
| 719 变体 `stock` 全 0 | 无库存/不可售，本条不得升级为获卡通道 |

## 六、影响与边界（别夸大）

已证实：

- 生产环境、零凭据，仅一个客户端自填的 `storeId` 头，即可完整读取 **169 个商品 / 719 个变体**的
  进货成本（`costPrice`）、成本毛利（`costMargin`）、平台毛利（`kstoreMargin`）、
  CCC 佣金率与金额、平台费率、定向 cohort 折扣率与内部 cohort ObjectId、
  周度购买限额、库存与上下架状态、面额与币种、品类内部 `CAT-*` 标识、兑换说明与 S3 附件地址；
- 该目录在公开目录（不带该头）中**不可完整寻址**（无头响应体积明显更小），
  即本访问绕过了「仅对已授权租户/已发布范围可见」的业务约束；
- 数据面逐字节稳定，可离线完整落盘，具备可复现性。

未证实（不要写进报告）：

- **无法据此下单或兑换**：719 个变体在 25+20 轮采样中 `stock` 恒为 `0`；
- 未取得券码 / 卡号 / 礼品卡 PIN / 订单号 / 任何 session；
- 篡改 `storeId` 为其它值是否可跨租户读取**其它店铺**目录 —— 本条未做跨租户矩阵，只证明了同名 store 下头值被消费；
- 写操作不可用（PUT/POST 被前置 Bearer 中间件挡住，见 kb#1271）。

⚠️ 口径提醒：prod 主目录 `/products` 的 `stock` 与同商品经 `landing-pages/{pageSlug}/products`
子路由读到的 `stock` 来自**不同数据源**（主目录全 0，子路由曾见 10000）。
**不能用主目录 stock 推断真实可售性**，也不能用子路由 stock 否定主目录的库存结论。

⇒ 定级 **medium**：内部商业业务数据（成本/毛利/佣金/定向折扣/限额）非预期读取 + 鉴权设计缺陷。

## 七、失败时的常见原因

1. **走了本机代理** → 响应被改写或命中缓存，体积/字段对不上。必须 `--noproxy '*'`
   或 python `ProxyHandler({})` / `trust_env=False`。这是本类目标第一假阴性来源。
2. **打 stage 主机** → stage 的 `/v1/stores/{slug}/products` 通常为空集（62B），
   会误判「无数据」。先确认环境：本条形态在 **prod** 主目录。
3. **只用单页就收工** → 只能拿到 100/169，且看不到 `hasMore=false` 的收口证据。
4. **`storeId` 传数字 id / 随机串** → 404 或空集；必须用真实 store slug。
5. **不带头直接判「公开可读」** → 无头返回的是较小集合（522530B），
   拿不到全量内部定价；必须做 A/B 体积对照。
6. **打的是主站前端域名**（`kstore.global` 等）而不是 CRM 后端域名 → SPA 兜底 200 HTML，无 JSON。
7. **把 `landing-pages/{slug}/products` 的 stock=10000 当主目录可售** → 两条读路径数据源不同口径分裂。
8. **尝试用 `storeId` 头绕写路由** → 已被证否（kb#1271），别浪费时间。
9. **TLS 抖动 / `unexpected eof while reading`** → 重试即 200，不作判据。

## 八、证伪条件

- 不带 `storeId` 头的响应与带头响应变为**逐字节相同** → 该头不再影响数据面，本条降级为「公开目录本就可读」；
- `GET /v1/stores/{任意}/products` 开始返回 `401/403` → 守卫已补；
- 篡改 `storeId` 为任意非空随机串时返回集合与合法店名一致，且**不含成本字段**
  → 头部语义变为无校验的公共开关，需重新定级；
- 全量 719 变体中出现 `stock>0` 或 `sellingPrice<=0` / `denomination.amount<=1`
  → 立即从「情报面」转「获卡链路」验证；
- 响应中 `costPrice` / `kstoreMargin` / `cohortDiscounts` 字段消失（仅剩 `sellingPrice`/`mrp`）
  → 厂商已修，本条不成立。

## 九、落盘与复核清单

- 原始响应：`r_1..r_5.json`（单页原样）、`prod_products_full.json`（169 商品 / 719 变体）、
  `stage_products_full.json`（91 / 303，对照）。
- 复核顺序：A/B 体积 → 分页 hasMore 收口 → distinct 去重计数 → 字段存在性 → 25 轮 md5 → 库存收口。
- 全程只读、只 `GET`；不写、不删、不改桶策略。