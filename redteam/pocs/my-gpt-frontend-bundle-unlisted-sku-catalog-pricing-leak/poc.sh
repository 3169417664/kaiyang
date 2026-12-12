# my-gpt.net 前端 bundle / SSR 商品目录信息泄露

## 结论

零凭据即可拿到**全量商品目录的内部结构**，包括：

- **未上架 SKU**：`{id:"plus-new", name:"ChatGPT Plus 新号成品", price:189, originalPrice:199, available:!1, badge:"待开放"}`
- 内部 `productId` 命名空间：`plus-direct` / `plus-new` / `pro-5x` / `pro-20x` / `pro-500` / `go-direct` / `codex-credits-${e}`
- **原价 + 售价双字段**（`originalPrice` 与 `price`）与全部档位定价
- SSR 侧 JSON-LD 还直接给出四档官方牌价与 `datePublished/dateModified`

## 复现

### 1. SSR JSON-LD（官方牌价）

```bash
H=https://my-gpt.net
curl -sS --noproxy '*' -H 'x-render-mode: ssr' "$H/codex-credits" -o c.html
# HTTP/2 200 / text/html;charset=utf-8 / 约 43554B
grep -o 'application/ld+json' c.html
```

HTML 内 `ItemList` 列出 4 档：

| 点数 | 价格(CNY) |
|---|---|
| 250 | 98 |
| 500 | 188 |
| 1000 | 379 |
| 2500 | 939 |

并附 `datePublished=2026-10-04`。

### 2. 公开 chunk 里的商品目录常量

```bash
grep -oE '/assets/(chunks/)?[A-Za-z0-9_.-]+\.js' c.html | sort -u > chunks.txt
while read -r u; do curl -sS --noproxy '*' "$H$u" -o "chunk_$(basename "$u")"; done < chunks.txt
grep -lE 'plus-new|originalPrice|待开放' chunk_*.js
```

命中 `chunk-7oCXZraW.js`（约 200KB+，公开压缩产物），偏移 15.9KB~18.0KB 的 `oe` 常量原文：

```js
{id:"plus-direct", family:"plus", name:"ChatGPT Plus 代充", price:179, originalPrice:189, badge:"推荐"}
{id:"plus-new",    family:"plus", name:"ChatGPT Plus 新号成品", price:189, originalPrice:199, available:!1, badge:"待开放"}
{id:"pro-5x",  family:"pro", price:859,  multiplier:"5x"}
{id:"pro-20x", family:"pro", price:1589, multiplier:"20x"}
{id:"pro-500", family:"pro", price:3880, badge:"新增档位"}
{id:"go-direct", family:"go", price:90, durationLabel:"1 个月"}
// codex 点数档：id:`codex-credits-${e}` 由 [[250,98],[500,188],[1e3,379],[2500,939]] map 生成
```

### 3. 阴性核对（防止夸大）

同批 13 个路由 `/codex /codex-credits /pro /plus /plans /renew /daichong /chatgpt-subscription /order /lookup /troubleshooting /blog /blog/codex-phone-verification` 全部 SSR 200、16141B~45045B 真实内容（非 61B 挑战页）；去重 62 个 `/assets` 中仅 4 个 chunk 为新落地，这 4 个 `grep fetch(` 与 `/api/` 均 0 命中 ⇒ **目录泄露不带来新接口**。

## 判据

1. `available:!1` = `false` = 未上架；`badge:"待开放"` 是运营占位文案。
2. `originalPrice`（划线价）与 `price`（售价）同时存在 ⇒ 可反算折扣与毛利区间。
3. `productId` 命名空间可枚举 ⇒ 为后续 productId 白名单/越界下单/未发布档位探测提供精确候选。

## 价值与边界

- 价值：未发布 SKU 清单、价格策略、成本-售价结构、后续下单接口的 ID 候选。
- 边界：这是**低危信息面**，公开牌价本身不算漏洞；不要把"前端能看到价格"写成高危。
- 未验证：`plus-new` 是否已在后端可用、`codex-credits-*` 是否可越界下单，均未实测。

## 常见失败

| 现象 | 原因 |
|---|---|
| 拿到 SPA 空壳 / JSON-LD 为空 | 没带 `x-render-mode: ssr` |
| 只看到在售 SKU | 只抓了首页，没抓引用的 chunk |
| chunk 404 | 抄了历史 hash，构建已轮换，需从当次 HTML 现取 |
| 全站都被挑战页挡 | 出口被风控，换出口或改用静态资源直取 |