#!/usr/bin/env bash
# object-cache-pro 调试注释泄露探针 + 盲注时间基线采集
# 用法: bash ocp_metrics_probe.sh https://TARGET [额外path ...]
# 说明: 零凭证、只读 GET。所有输出落当前目录 ocp_out/

set -u
TARGET="${1:-https://TARGET}"; TARGET="${TARGET%/}"; shift || true
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
OUT=ocp_out; mkdir -p "$OUT"
PATHS=("$@"); [ ${#PATHS[@]} -eq 0 ] && PATHS=("/" "/?nocache=$RANDOM" "/__ocp_nonexistent_$RANDOM")

grab() {  # $1=url $2=tag -> 打印 http_code + 该行注释
  local url="$1" tag="$2"
  curl -s -A "$UA" --max-time 25 -D "$OUT/$tag.hdr" -o "$OUT/$tag.html" -w '%{http_code}' "$url" > "$OUT/$tag.code"
  printf '[%s] %s -> HTTP %s  size=%s\n' "$tag" "$url" "$(cat "$OUT/$tag.code")" "$(wc -c < "$OUT/$tag.html")"
  grep -o '<!--plugin=object-cache-pro[^>]*-->' "$OUT/$tag.html" | head -1
  grep -qi 'cf-cache-status' "$OUT/$tag.hdr" && grep -i 'cf-cache-status\|cache-control\|x-cache' "$OUT/$tag.hdr"
}

## 1) 多路径采样：确认注释是"每个页面都带"还是个别页面
i=0
for p in "${PATHS[@]}"; do
  i=$((i+1)); grab "$TARGET$p" "p$i"
done

## 2) 指标解析（把 metric#k=v 转成 k<TAB>v）
COMMENT=$(grep -oh '<!--plugin=object-cache-pro[^>]*-->' "$OUT"/*.html | head -1)
if [ -z "$COMMENT" ]; then
  echo "NO COMMENT: 注释被去掉了（minify/remove-comments 插件）或 object cache 未开 debug"
  exit 1
fi
echo "== parsed metrics =="
echo "$COMMENT" | tr ' ' '\n' | sed -n 's/^metric#//p' | tr '=' '\t'

## 3) 同一 URL 连打两次，看计数器增量（判缓存策略）
#   hits 涨   -> 该 path 命中 Redis 对象缓存
#   misses 涨 -> 该 path 未缓存/缓存被绕过
echo "== delta on same url (2 requests, 3s apart) =="
grab "$TARGET/" "d1" >/dev/null; sleep 3; grab "$TARGET/" "d2"
for t in d1 d2; do
  echo "-- $t"
  echo "$(grep -oh '<!--plugin=object-cache-pro[^>]*-->' "$OUT/$t.html" | head -1)" \
    | tr ' ' '\n' | sed -n 's/^metric#//p' | tr '=' '\t'
done

## 4) 时间基线（时间型盲注用）：同 path 采 N 次，输出 ms-total / ms-cache / sql-queries
#   用法: 先跑基线，再带 payload 跑同样次数，比较中位数与方差；差值稳定 >3x 方差才算有效信号
echo "== timing baseline (5x same path) =="
for n in 1 2 3 4 5; do
  curl -s -A "$UA" --max-time 25 -o "$OUT/t$n.html" "$TARGET/"
  grep -oh '<!--plugin=object-cache-pro[^>]*-->' "$OUT/t$n.html" | head -1 \
    | grep -oE 'metric#(sql-queries|ms-total|ms-cache)=[0-9.]+' | tr '\n' ' '; echo
  sleep 2
done

## 5) 附带版本泄露：404 页插件版本（Yoast 等）
echo "== version disclosure on 404 =="
curl -s -A "$UA" --max-time 25 "$TARGET/__ocp_404_$RANDOM" \
  | grep -oE '(Yoast SEO plugin v[0-9.]+|optimized with the [A-Za-z0-9 _-]+ plugin v[0-9.]+)' | head -5

## 判据表
# 命中: 任一匿名页面 HTML 出现 <!--plugin=object-cache-pro client=phpredis metric#hits=... -->
#       且 cf-cache-status: DYNAMIC / x-cache: MISS 之类能证明源站直出（非 CDN 缓存副本）
# 失效: 所有路径都无该注释；或注释只在带登录 Cookie 的响应里（则不算匿名泄露）
# 指标含义:
#   hits/misses/hit-ratio  对象缓存读命中情况，hit-ratio 低说明缓存碎片化或 ttl 太短
#   bytes                  Redis 中对象缓存占用（估算站点规模/容量）
#   prefetches             预取次数（正常应接近 0，异常高说明有 prefetch 被滥用风险）
#   store-reads/writes     缓存 store 层读写次数；store-writes 随匿名请求增长 = 匿名可写缓存键
#   store-hits/misses      store 层命中率
#   sql-queries            本次请求执行的 SQL 条数 —— 时间型盲注的量化基线
#   ms-total/ms-cache/avg  请求总耗时 / 缓存耗时 / 单次缓存均值 —— 时间型盲注的量化基线
# 利用方向（只读，别写数据）:
#   1) 用 hits/misses 增量 + cf-cache-status 判定某个 URL 是否真的绕过/命中缓存（找未缓存的高成本页面做 DoS 评估）
#   2) 用 sql-queries/ms-total 做时间型 SQLi 的基线：payload 使查询数或耗时产生稳定偏移即为注入信号
#   3) bytes + hit-ratio 变化可推断促销/攻击流量规模
#   4) 404 页插件版本 -> 对照该插件历史漏洞，缩小攻击面（版本号本身不构成漏洞）