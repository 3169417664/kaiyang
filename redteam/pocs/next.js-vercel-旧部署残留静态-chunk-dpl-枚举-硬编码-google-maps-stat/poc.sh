#!/usr/bin/env bash
# Next.js/Vercel 旧部署残留 chunk → 第三方 API key 提取与无 Referer 验活
# 用法: ./vercel_dpl_keycheck.sh <TARGET_HOST> <dpl_ID> <CHUNK_PATH>
#   例: ./vercel_dpl_keycheck.sh www.example.com dpl_xxxxxxxx /_next/static/chunks/10252747.43bfd66cb3cefbe9.js
set -u
T="${1:?target host}"
DPL="${2:?dpl id}"
CH="${3:?chunk path (以 /_next/static/... 开头)}"
OUT="oldjs"; mkdir -p "$OUT"
BASE="https://$T"

echo "== [0] 平台确认 =="
curl -sS --noproxy '*' -D - -o /dev/null "$BASE/" | grep -iE '^(HTTP/|server:|x-vercel|x-nextjs|x-matched-path)'

echo "== [1] 取历史部署残留 chunk =="
F="$OUT/$(basename "$CH")"
curl -sS --noproxy '*' -w '[HTTP %{http_code} | %{size_download}B | %{content_type}]\n' \
     -o "$F" "$BASE$CH?dpl=$DPL"
echo "saved -> $F"

echo "== [2] 扫第三方 key =="
grep -oE 'AIza[0-9A-Za-z_-]{35}' "$F" | sort -u
grep -oE 'key=[A-Za-z0-9_-]{35,45}' "$F" | sort -u

echo "== [3] 无 Referer 验活 =="
K=$(grep -oE 'AIza[0-9A-Za-z_-]{35}' "$F" | head -1)
[ -z "${K:-}" ] && { echo "no google key found"; exit 0; }
curl -sS --max-time 20 -o /dev/null \
  -w 'noreferer : %{http_code} %{size_download} %{content_type}\n' \
  "https://maps.googleapis.com/maps/api/staticmap?center=0,0&zoom=1&size=60x60&key=$K"

echo "== [4] 第三方 Referer 验活 =="
curl -sS --max-time 20 -o /dev/null -H 'Referer: https://evil.example/' \
  -w 'evilref   : %{http_code} %{size_download} %{content_type}\n' \
  "https://maps.googleapis.com/maps/api/staticmap?center=0,0&zoom=1&size=60x60&key=$K"

echo "== [5] 负控：当前线上构建是否还含该 key =="
echo "# 抓当前首页引用的 chunk，逐个 grep 同一 key；grep 不到 = 仅旧部署残留"
curl -sS --noproxy '*' "$BASE/" | grep -oE '/_next/static/chunks/[A-Za-z0-9_./-]+\.js' | sort -u | head -100 \
 | while read -r p; do
     b=$(curl -sS --noproxy '*' "$BASE$p" | grep -c "$K" || true)
     [ "$b" -gt 0 ] && echo "HIT current build: $p"
   done
echo "done"