#!/usr/bin/env bash
# 目的：判定「公开商品列表页是否随 SSR/RSC 载荷匿名下发后台运营字段」
# 适用：Next.js（x-powered-by: next.js，App Router / RSC flight）代充、发卡、虚拟商品站
# 铁律：零Cookie 起步 + --noproxy '*' 直连；所有统计都基于【原始 body】，不是渲染后的 DOM
set -u

H="${1:-https://<TARGET_HOST>}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
OUT=body_products.html

# ── 1) 基线请求：状态码 / 长度 / 标题（长度本身是版本指纹，改版会变）────────────
curl -sk --noproxy '*' -m 40 -A "$UA" -o "$OUT" \
     -D headers.txt \
     -w 'HTTP=%{http_code} LEN=%{size_download}\n' "$H/products"
grep -ao '<title>[^<]*</title>' "$OUT" | head -1
grep -iE '^(x-powered-by|server|content-encoding|via):' headers.txt

# ── 2) 核心判据：后台运营字段是否随公开页下发 ─────────────────────────────────
for f in commissionAmount originalPrice firstOrderDiscount homeSortOrder \
         rewardable soldOut orderable warrantyDays termMonths; do
  printf '%-20s %s\n' "$f" "$(grep -ao "$f" "$OUT" | wc -l)"
done
# 命中形态：每个字段计数 ≈ SKU 数
#   本例 53 个 SKU：homeSortOrder/rewardable/soldOut/orderable 各 53
#   commissionAmount 46 / originalPrice 50 / firstOrderDiscount 42（视各 SKU 是否配置）
# 若全部为 0：先确认 content-encoding（br/gzip 未解压）→ 重发加 --compressed 再统计

# ── 3) 取可读证据：完整 SKU 对象 + 内部编号清单 ────────────────────────────────
grep -aoE '\\"skus\\":\[.{0,800}' "$OUT" | head -1
grep -aoE '\\"id\\":\\"LIST-[0-9]+' "$OUT" | sort -u | head -10

# ── 4) 反证：证明数据来自真实业务路由，而不是泛化 404 / SPA 兜底壳 ──────────────
for p in /login /admin /api /docs /healthz /metrics; do
  printf '%-10s ' "$p"
  curl -sk --noproxy '*' -m 20 -o /dev/null -A "$UA" \
       -w '%{http_code} %{size_download}\n' "$H$p"
done
# 期望：这些路径与 /products 的 200 + 数百 KB 明显不同（本例均 404、约 19794B）

# ── 5) 影响面核对（只做定性，不产生写入）──────────────────────────────────────
# · commissionAmount  → 每单分销佣金，可直接算返佣成本与分销利润结构
# · originalPrice     → 成本/划线基线价，与 value/fromPrice 对比得出毛利率
# · firstOrderDiscount→ 首单让利空间
# · LIST-xxxxxx       → 站内内部商品编号，可继续用于其他接口（下单/详情/后台）的 id 探测
# · homeSortOrder     → 首页排序权重，反映运营主推与清库存优先级
# · soldOut/orderable → 实时库存状态