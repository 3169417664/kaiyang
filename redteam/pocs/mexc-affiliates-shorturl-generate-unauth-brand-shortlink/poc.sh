#!/usr/bin/env bash
# MEXC affiliates 短链生成接口零鉴权验证
# 用法: bash mexc_shorturl_generate_unauth.sh https://affiliates.mexc.com
set -u
A="${1:-https://affiliates.mexc.com}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(curl -sS -m 30 --noproxy '*' -A "$UA")

echo "== [1] anon generate"
R=$("${C[@]}" -X POST "$A/api/agent/main/shortUrl/generate" \
  -H 'Content-Type: application/json' -H 'Accept: application/json' \
  -d '{"host":"https://www.mexc.com/mexc-affiliate-poc?x=.mexc.com","type":"3"}')
echo "$R"
URL=$(printf '%s' "$R" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("data",""))' 2>/dev/null)
[ -z "${URL:-}" ] && { echo "generate failed, stop"; exit 1; }

echo "== [2] follow short link (expect 301, Location controlled by host)"
"${C[@]}" -D - -o /dev/null "$URL" | grep -Ei '^(HTTP|location)'

echo "== [3] another host -> new code (no rate limit, 5 rapid posts)"
for i in $(seq 1 5); do
  "${C[@]}" -X POST "$A/api/agent/main/shortUrl/generate" \
    -H 'Content-Type: application/json' \
    -d "{\"host\":\"probe-$i.mexc.com\",\"type\":\"3\"}"; echo
done

echo "== [4] boundary: non-mexc host (expect code 600 源链接不合法)"
"${C[@]}" -X POST "$A/api/agent/main/shortUrl/generate" -H 'Content-Type: application/json' \
  -d '{"host":"https://evil.example.com/x","type":"3"}'; echo