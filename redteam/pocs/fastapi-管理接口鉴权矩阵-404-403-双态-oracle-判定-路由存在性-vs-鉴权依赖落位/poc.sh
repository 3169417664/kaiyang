#!/bin/bash
# FastAPI 管理接口鉴权矩阵探针 —— 零写入
# 用法: ./m.sh https://card.zzshu.pro "/api/admin/cdk/batch:POST" "/api/admin/bank-card/export:GET"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
BASE="$1"; shift
ORIGIN="$BASE"
probe() {
  m="${1%%:*}"; p="${1#*:}"
  body=$(mktemp)
  code=$(curl -sk --noproxy '*' -m 20 -o "$body" -w '%{http_code}' -X "$m" "$BASE$p" \
    -H "User-Agent: $UA" -H "Origin: $ORIGIN" -H "Referer: $ORIGIN/admin" -H "Accept: */*" \
    -H "Content-Type: application/json" --data-binary '{}')
  printf '%s\t%s\t%sB\t%s\n' "$m" "$p" "$code" "$(wc -c < "$body" | tr -d ' ')"
  head -c 80 "$body"; echo
  rm -f "$body"; sleep 5.5
}
# 0) 先取三态基线：不存在路径必须打两条(前缀内 / 前缀外)
echo "== 基线 =="
probe "GET:/api/admin/__nonexistent_probe_zzz999"
probe "GET:/api/__nonexistent_probe_zzz888"
echo "== 目标路由 =="
for r in "$@"; do probe "$r"; done