#!/usr/bin/env bash
# WordPress + LiteSpeed/Apache autoindex 侦察：
#   1) /wp-content/uploads/ 与 /wp-includes/ 目录列举判定
#   2) uploads 按 YYYY/MM 递归枚举，输出每月文件数与全量清单
#   3) readme.html + generator meta 取精确版本
#   4) 敏感路径阴性对照
# 用法: ./wp_autoindex.sh https://blog.example.com [起始年] [结束年]
set -u

BASE="${1:?usage: $0 https://host [start_year] [end_year]}"
BASE="${BASE%/}"
Y0="${2:-2022}"
Y1="${3:-$(date +%Y)}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'
# 前置 JS 挑战（LiteSpeed/hc 系）手动置位即可过；无挑战留空
COOKIE="${COOKIE:-hc_js_gate=1}"
OUT="${OUT:-./autoindex_out}"
mkdir -p "$OUT"

get() { curl -sS -m 20 -A "$UA" -H "Cookie: $COOKIE" "$1"; }
code() { curl -sS -m 20 -o /dev/null -w '%{http_code}' -A "$UA" -H "Cookie: $COOKIE" "$1"; }

echo "== 1) autoindex 判定 =="
for d in /wp-content/uploads/ /wp-includes/ /wp-content/plugins/; do
  f="$OUT/$(echo "$d" | tr '/' '_').html"
  c=$(curl -sS -m 20 -o "$f" -w '%{http_code}' -A "$UA" -H "Cookie: $COOKIE" "$BASE$d")
  if grep -q "Index of $d" "$f" 2>/dev/null; then
    n=$(grep -oE 'href="[^"?]+"' "$f" | grep -v '\.\./' | wc -l)
    echo "[+] $d -> HTTP $c  LISTING 条目=$n"
  else
    echo "[-] $d -> HTTP $c  非目录列举"
  fi
done

echo
echo "== 2) uploads 按 YYYY/MM 递归 =="
TOTAL=0
: > "$OUT/files.txt"
for y in $(seq "$Y0" "$Y1"); do
  page=$(get "$BASE/wp-content/uploads/$y/")
  echo "$page" | grep -q "Index of /wp-content/uploads/$y" || continue
  echo "[year] $y"
  for m in $(echo "$page" | grep -oE 'href="[0-9]{2}/"' | sed -E 's/href="//;s#/"##' | sort -u); do
    mp=$(get "$BASE/wp-content/uploads/$y/$m/")
    echo "$mp" | grep -q "Index of /wp-content/uploads/$y/$m" || continue
    # 只取文件名链接，排除目录与上级
    echo "$mp" | grep -oE 'href="[^"?/][^"?]*"' | sed -E 's/href="//;s/"$//' \
      | grep -v '^$' | sed "s#^#/wp-content/uploads/$y/$m/#" >> "$OUT/files.txt"
    n=$(grep -c "/wp-content/uploads/$y/$m/" "$OUT/files.txt")
    echo "  $y/$m  $n"
  done
done
sort -u -o "$OUT/files.txt" "$OUT/files.txt"
TOTAL=$(wc -l < "$OUT/files.txt")
echo "[+] 文件总数(去重): $TOTAL -> $OUT/files.txt"
echo "[+] 扩展名分布:"
sed -E 's/.*\.//' "$OUT/files.txt" | tr 'A-Z' 'a-z' | sort | uniq -c | sort -rn | head -20
echo "[+] 敏感关键词命中（备份/导出/数据/配置）:"
grep -iE '\.(sql|zip|rar|tar|gz|7z|bak|old|swp|log|env|json|csv|xls|xlsx)$|backup|dump|export|invoice|password' "$OUT/files.txt" || echo "    (无)"

echo
echo "== 3) 版本指纹 =="
g=$(get "$BASE/" | grep -oE '<meta name="generator" content="[^"]*"' | head -1)
echo "generator: ${g:-未取到}"
printf 'readme.html -> '; c=$(code "$BASE/readme.html"); echo "HTTP $c"
if [ "$c" = "200" ]; then
  get "$BASE/readme.html" | grep -oiE 'Version [0-9]+\.[0-9]+(\.[0-9]+)?' | head -3
fi

echo
echo "== 4) 敏感路径阴性对照（403=被规则拦，404=不存在，200=泄露）=="
for p in /.env /.git/config /wp-config.php.bak /wp-config.php~ /wp-content/debug.log /wp-content/uploads/debug.log /error_log; do
  printf '%-32s -> ' "$p"
  code "$BASE$p"; echo
done