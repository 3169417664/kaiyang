# KStore 真实上游 platform-exlr8 服务：零凭据、零请求头的 /v1/stores/* 读面（绕过 CRM 网关）

## 一、一句话结论

`{prod|stage}-platform-exlr8.exlr8now.com` 是 KStore 对外 CRM 主机的**真实上游数据面**，两者是
**独立鉴权域**（Go 服务，包名 `platformExlr8`）。其以下四个读接口在
**零 Cookie / 零 Authorization / 零 token，且不带任何自定义请求头（包括 `storeId`）** 的条件下直接 `200`：

| 端点 | prod 实测 | stage 实测 |
|---|---|---|
| `GET /v1/stores/{slug}/configs` | 200 / 18551B / 49 个配置键 | 200 / 32639B |
| `GET /v1/stores/{slug}/products` | 200 / 110684B（首页） | 200 / 55568B |
| `GET /v1/stores/{slug}/landing-pages` | 200 / 9322B（含 campaignID） | 200 / 9269B |
| `GET /v1/stores/{slug}/categories` | 200 / 97009B（完整分类树 + banner 图 URL） | 200 / 16582B |

商品目录可完整导出：prod 分两页 `100 + 69`（`pagination.hasMore` 由 true→false）合计
**169 distinct productID / 169 slug / 719 变体**；stage 单页 **91 商品 / 303 变体**。
变体对象明文含 `costPrice`（进货成本）、`costMargin`、`platformFeePercentage`（平台费率）、
`cohortDiscounts`（定向 cohort 折扣率与内部 cohort ID）、`margin` / `sellingMargin` / `mrp` /
`sellingPrice` / `stock` / `sku` 等；商品级含 `countryAvailability` / `currency` /
`redemptionInstructions` / `redemptionURL` / `termsAndConditions` / `userPurchaseLimits` /
`brandConsentConfig` / `attachments` / `specificationText` 等。
店铺级 configs 返回 `allowedThirdPartyClientIDs` 等 49 个键。

> 关键点：**这条不是「CRM 的 storeId 头缺陷」的重复**（见第二节）。上游根本不消费 `storeId` 头，
> 它只是把 `/v1/stores/*` 整棵子树从鉴权中间件里豁免掉了，所以暴露面比 CRM 更宽。

## 二、与既有条目的关系（先看这里，别重复造轮子）

- **kb#1276**（prod CRM `/v1/stores/{slug}/products`）：判据是**`storeId` 请求头被服务端消费** ——
  不带头的 522530B 与带头的 905035B 显著不同。**本条的判据恰恰相反**：上游带不带该头**逐字节相同**，
  头完全无效。两者是同一产品的**两套鉴权设计**，不可互相套用判据。
- **kb#838**（prod CRM `/v1/stores/{slug}/configs` + `/landing-pages/{slug}/products`）：
  判据是固定头 `Source: website`。上游不需要它。
- **kb#1133 / #1030 / #1065 / #989 / #1296 / #1284 / #861**：全部针对
  `{prod|stage}-platform-kstore-crm.kstore.global`（CRM 主机，不同挂载子树）。
- **kb#1271（negative）**：CRM 写路由被前置 Bearer 中间件挡住。本条在其上游侧独立复核：
  写路由 `PUT /v1/stores/{id}/products`、`PUT /landing-pages` 确实注册（其它方法回
  `405 allow: PUT, GET`），但 `PUT` 返回 `401/111B`，与全局未知路径同形 ⇒ **同样无写能力**。
- **主机与鉴权层次都不同**：上游是独立域名（`exlr8now.com`），直接绕过 CRM 网关的全部中间件，
  建议作为独立条目维护，不要合并进 CRM 条。

## 三、前置条件

1. 零账号、零 Cookie、零 Authorization / Bearer / token —— 请求里一个都不带。
2. **零自定义请求头**：`storeId`、`Source`、`x-client-id`、`user-jwt-token` 均不需要；
   上游对 `storeId` 完全无视。
3. 必须能解析并直连 `*.exlr8now.com`。
4. **必须绕本机代理直连**：`curl --noproxy '*'`；python 用
   `urllib.request.build_opener(ProxyHandler({}))` 或 `requests(trust_env=False)`。
   本机 mitmproxy 会改写/超时，是本类目标的第一假阴性来源。
5. `{slug}` 必须是真实存在的 store slug。注意：**不存在的店名仍返回 HTTP 200**，
   要判 body（`{"error":"Resource not found","errCode":"RECORD_NOT_FOUND"}`）。
6. 只发 `GET`。

## 四、复现步骤（真实请求 / 真实回显）

```bash
U=https://prod-platform-exlr8.exlr8now.com        # stage: https://stage-platform-exlr8.exlr8now.com
S=<store-slug>                                    # 真实 store slug
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(--noproxy '*' -sS -m 30 -A "$UA")
```

### 步骤 0 —— 四个读端点基线（8/8 全 200）

```bash
for p in configs products landing-pages categories; do
  curl "${C[@]}" -o /dev/null -w "$p %{http_code} %{size_download}\n" "$U/v1/stores/$S/$p"
done
```

实测 prod：`configs 200 18551` · `products 200 110684` · `landing-pages 200 9322` · `categories 200 97009`；
stage：`32639 / 55568 / 9269 / 16582`。
**请求未带任何 Cookie / Authorization / user-jwt-token / x-client-id / storeId 头。**

原始请求形态：

```http
GET /v1/stores/{slug}/configs HTTP/2
Host: prod-platform-exlr8.exlr8now.com
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36

（无 Cookie、无 Authorization、无 storeId 头）
```

```http
HTTP/2 200
content-type: application/json
content-length: 18551

{"allowedThirdPartyClientIDs":null,"backgroundColor":"#1f3338","cashbackConfig":{"cashbackPercentage":0,"enabled":false,...},...}
```

### 步骤 1 —— 核心判据 A：`storeId` 头对上游完全无效

固定 `path=/v1/stores/{slug}/products?limit=5`，只改请求头：

```bash
for h in "" "storeId: $S" "storeId: zz-rand-store"; do
  printf '%-26s ' "${h:-<no-header>}"
  curl "${C[@]}" ${h:+-H "$h"} "$U/v1/stores/$S/products?limit=5" | md5sum
done
```

实测四组（含另一真实店 slug 作取值）**全部 200 / 30608B / md5 相同**，逐字节一致。
反向只改路径段：`/v1/stores/<另一真实店slug>/products` → 200 / 130439B，商品 `storeID` 全为该店。

⇒ **只有 URL 路径段决定租户；CRM 侧「必须构造 `storeId` 头才解锁目录」的附加语义在上游不存在。**
这正是「上游暴露面比 CRM 更宽」的量化证据，也是不要把它并入 kb#1276 的理由。

### 步骤 2 —— 核心判据 B：与 CRM 主机响应逐字节不同（确证绕过网关）

同 URL 只换 host 到 `{prod|stage}-platform-kstore-crm.kstore.global`（不带 `storeId` 头）：

```bash
for p in configs products landing-pages categories; do
  echo "== $p"
  curl "${C[@]}" "$U/v1/stores/$S/$p" | md5sum
  curl "${C[@]}" "https://prod-platform-kstore-crm.kstore.global/v1/stores/$S/$p" | md5sum
done
```

实测 8/8 md5 全不同：

| 端点 | 上游 md5 / 体积 | CRM md5 / 体积 |
|---|---|---|
| prod products | `617a4e30` / 110684B | `a0710fae` / 127251B |
| prod configs | `3c5e3333` / 18551B | `e9e2b2ae` / 20218B |
| prod landing-pages | `7a9c83de` / 9322B | `1bdb3196` / 27681B |
| stage configs | `c1641d7b` / 32639B | `5ed6cb2d` / 10346B |

⇒ 上游是剥离了 CRM 中间件/包装层的**另一份数据面**，不是同一响应的复用。

### 步骤 3 —— 阴性对照：不是「全站放开」，也不是 catch-all

```bash
curl "${C[@]}" -o /dev/null -w '%{http_code} %{size_download}\n' "$U/v1/zz-rand-9f3a"
# 期望 404 / 19B：404 page not found     （Go mux 未命中）

for p in orders products cohorts cart jobs uploads; do
  curl "${C[@]}" -o /dev/null -w "$p %{http_code} %{size_download}\n" "$U/v1/$p"
done
# 期望全部 401 / 111B：{"error":"Authentication required","errCode":"UNAUTHORIZED","requestId":"..."}
```

207 词扫射 × prod+stage：非 `404|19` 的命中仅 8 条 ——
`/v1/stores/*`（200）与 `/v1/contents/{faqs,contactInfo}`（200），
其余真实注册路由（orders/products/cohorts/cart/jobs/uploads 等）全部 `401/111`。
⇒ **只有 `/v1/stores/*` 与 `/v1/contents/*` 被豁免，其它路由的守卫仍在。**

### 步骤 4 —— 店名校验在上游（证明不是无条件返回数据）

```bash
curl "${C[@]}" "$U/v1/stores/zz-rand-store/configs"
# HTTP 200 | 110B | {"error":"Resource not found","errCode":"RECORD_NOT_FOUND"}
curl "${C[@]}" -o /dev/null -w '%{size_download}\n' "$U/v1/stores/$S/configs"   # 200 | 18551B
```

真实店 → 200 + 真实配置；随机店名 → **HTTP 仍是 200，但业务体拒绝**。
⚠️ 所以**不能只看 HTTP 状态码判命中**，必须看 body 是否含真实配置键 / 商品数组。

### 步骤 5 —— 分页拖全量（单页只有 100/169）

第 1 页：

```http
GET /v1/stores/{slug}/products?limit=100 HTTP/2
Host: prod-platform-exlr8.exlr8now.com
User-Agent: <Chrome/131>
```

第 2 页（`nextCursor` 含 `:`，用 `urllib.parse.quote(cursor, safe="")` 编码更稳）：

```http
GET /v1/stores/{slug}/products?limit=100&nextCursor=9999__2026-02-22T05:38:33.996Z__699a965998f002221ea32b8d HTTP/2
Host: prod-platform-exlr8.exlr8now.com
```

```python
import json, urllib.request, urllib.parse

BASE = "https://prod-platform-exlr8.exlr8now.com"; SLUG = "<store-slug>"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))   # 禁环境代理

def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    with opener.open(req, timeout=30) as r:          # 注意：不加任何 storeId / Cookie
        return r.status, r.read()

prods, variants, cursor, page = {}, {}, None, 0
while True:
    page += 1
    u = f"{BASE}/v1/stores/{SLUG}/products?limit=100"
    if cursor:
        u += "&nextCursor=" + urllib.parse.quote(cursor, safe="")
    st, body = get(u)
    d = json.loads(body)
    for p in d.get("products") or []:
        prods[p.get("productID")] = p.get("slug")
        for v in p.get("variants") or []:
            variants[v.get("variantID")] = v
    pg = d.get("pagination") or {}
    print(f"page {page}: {st} {len(body)}B products={len(d.get('products') or [])} hasMore={pg.get('hasMore')}")
    if not pg.get("hasMore"): break
    cursor = pg.get("nextCursor")

print("distinct products", len(prods), "distinct variants", len(variants))
print("stock>0", sum(1 for v in variants.values() if (v.get("stock") or 0) > 0))
print("sellingPrice<=0", sum(1 for v in variants.values() if (v.get("sellingPrice") or 0) <= 0))
print("redemptionURL non-empty", sum(1 for v in variants.values() if v.get("redemptionURL")))
json.dump({"products": prods, "variants": variants}, open("up_products_full.json", "w"), ensure_ascii=False)
```

实测：prod `page1 200 / 100 商品 / hasMore=true`，`page2 200 / 69 商品 / hasMore=false`
→ **169 distinct productID / 169 slug / 719 变体**；stage 单页 **91 商品 / 303 变体 / hasMore=false**。

### 步骤 6 —— 字段核对（证明是内部定价，不是公开售价）

变体级字段（prod + stage 并集）：
`cohortDiscounts` / `costMargin` / `costPrice` / `margin` / `mrp` / `sellingMargin` /
`sellingPrice` / `platformFeePercentage` / `stock` / `isPlatformFeeApplicable` / `sku` /
`mobileRechargeConfig` / `variantID`。

商品级字段：`attachments` / `brandConsentConfig` / `brandEmailMessage` / `categories` /
`countryAvailability` / `currency` / `redemptionInstructions` / `redemptionURL` / `seo` /
`specificationText` / `termsAndConditions` / `userPurchaseLimits` / `variants`。

店铺配置：`allowedThirdPartyClientIDs`（实测非空，值为第三方 client ID 白名单，已脱敏）、
`backgroundColor` / `bodyFont` / `cashbackConfig` 等 49 个键。

⇒ 成本价、成本毛利、平台费率、定向 cohort 折扣率全部明文可取。

### 步骤 7 —— 写面复核（阴性，别外推）

```bash
curl "${C[@]}" -X PUT "$U/v1/stores/$S/products" -o /dev/null -w '%{http_code} %{size_download}\n'
curl "${C[@]}" -X POST "$U/v1/stores/$S/products" -o /dev/null -w '%{http_code} %{size_download}\n'
```

实测：`PUT` 与 `POST/PATCH/DELETE` 都路由已注册（后者回 `405`，`allow: PUT, GET`），
但 `PUT` → `401 / 111B`，与全局未知路径的 401 逐字节同形 ⇒ **无写能力**。

## 五、判据表

| 观测 | 含义 |
|---|---|
| 四端点零凭据、零自定义头 → 200 + 真实 JSON | `/v1/stores/*` 子树被整棵豁免鉴权 |
| `storeId` 四种取值响应逐字节相同（md5 一致） | 上游不消费该头；与 kb#1276 的 CRM 头语义是两套设计 |
| 同 URL 换 host 到 CRM 主机 → md5/体积全不同 | 上游是独立数据面，绕过 CRM 全部中间件 |
| 未注册路径 `404/19B`；其它 `/v1` 真实路由 `401/111B` | 不是全站放开，也不是 catch-all，缺陷定位到 stores/contents 子树 |
| 随机店名 → HTTP 200 但 `RECORD_NOT_FOUND` | 上游确有店名校验，判命中要看 body |
| `hasMore` true→false 且去重出 169/719 | 数据面可完整导出，非单页快照 |
| `stock>0 = 0`、`sellingPrice<=0 = 0`、`redemptionURL` 空 | 无可售变体、无兑换载体 ⇒ 不是获卡通道 |
| `PUT` → `401/111` 与未知路径同形 | 写面仍被全局守卫挡住 |

## 六、影响与边界（别夸大）

**已证实**：零凭据、零请求头读取

- prod 169 商品 / 719 变体、stage 91 商品 / 303 变体的**完整内部定价**
  （`costPrice` / `costMargin` / `platformFeePercentage` / `cohortDiscounts` / `margin` / `mrp` / `stock`）；
- prod 97009B / stage 16582B 的完整分类树与 banner 图 URL；
- 店铺级配置 49 键，含 `allowedThirdPartyClientIDs` 实际白名单值；
- 两主机的真实 FAQ 与客服联系方式（`/v1/contents/{faqs,contactInfo}`）。

**未证实 / 不要写进报告**：

- 全量变体 `stock > 0` 计数为 **0**（prod 0/719、stage 0/303），`sellingPrice <= 0` 为 0 条，
  `redemptionURL` 非空为 0 条，`isActive` 全 true 且 `isDeleted` 全 false
  ⇒ **无任何可售变体、无券码/卡号/PIN、无订单、无会话**；
- 未取得任何身份或权限（无账号、无后台、无 API 密钥、无签名密钥）；
- 写面不可用（`PUT` → 401）。

⇒ 定级 **medium**：内部商业定价与店铺配置非预期读取 + 独立鉴权域旁路。

## 七、失败时的常见原因

1. **走了本机代理** → 响应被改写或超时，体积/md5 对不上。必须 `--noproxy '*'`
   或 python `ProxyHandler({})` / `trust_env=False`。第一假阴性来源。
2. **只打 CRM 主机**（`*-platform-kstore-crm.*`）→ 拿到的是网关包装层，判据完全不同。
   本条必须打 `*-platform-exlr8.exlr8now.com`。
3. **迷信 `storeId` 头** → 上游忽略它；带与不带逐字节相同，别把「带头后 200」当成头生效的证据。
4. **只看 HTTP 状态码** → 不存在的店名也返 `200` + `RECORD_NOT_FOUND`；
   必须检查 body 是否含 `products[]` / `configs` 键。
5. **只用单页收工** → 只能拿到 100/169，看不到 `hasMore=false` 的收口证据。
6. **store slug 不存在** → 业务体 `RECORD_NOT_FOUND`，不是鉴权问题。
7. **期望通过本路径获卡** → 库存全 0、无 redemptionURL，这条只是情报面。
8. **TLS 抖动 / `unexpected eof while reading`** → 重试即 200，不作判据。

## 八、证伪条件

- `/v1/stores/{任意}/configs|products` 开始返回 `401/111` ⇒ 守卫已补，本条不成立；
- **不带任何头**返回 401，而带 `storeId` 头才 200 ⇒ 上游已引入 CRM 式头语义，
  本条需并入 kb#1276 重新评估；
- 上游与 CRM 主机响应变为逐字节相同 ⇒ 网关层已统一，本条降级为 kb#1276/#838 的子集；
- 任一变体出现 `stock>0` 且 `sellingPrice>0` 且 `isActive=true` ⇒ 升级为可下单，需重定级；
- 捕获到订单 / 券码 / 卡号字段 ⇒ 升级为 critical。

## 九、落盘与复核清单

- 原始响应：`base_*.body`、`up_prod_products_full.json` / `up_stage_products_full.json`、
  `v1scan_*.tsv`（207 词扫射结果）、`method_matrix_prod_stage.txt`（方法矩阵）、
  `hdr_*.txt`（头 A/B）、`b2c_*.txt`、`contents_enum.json`。
- 复核顺序：四端点基线 → `storeId` 头 A/B（应全等）→ CRM 对照 md5（应全不同）
  → 404/401 阴性对照 → 分页 hasMore 收口 → distinct 去重 → 字段存在性 → 库存/兑换载体收口。
- 全程只读、只 `GET`；不写、不删、不改配置。