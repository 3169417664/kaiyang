#!/usr/bin/env bash
# Go net/http FileServer autoindex 枚举器
# 用法: ./go_fileserver_autoindex_enum.sh http://TARGET:PORT
set -u
BASE="${1:?usage: $0 http://host:port}"
OUT="./autoindex_$(echo "$BASE" | md5sum | cut -c1-8)"
mkdir -p "$OUT"

fetch() { curl -sS --noproxy '*' -m 10 -w '\n%{http_code} %{size_download} %{content_type}' "$1"; }

echo "[*] 前置判定: $BASE/css/"
fetch "$BASE/css/" | tail -1

echo "[*] BFS 目录枚举 -> $OUT"
printf '%s\n' "$BASE/" > "$OUT/queue"
: > "$OUT/dirs.txt"; : > "$OUT/files.txt"
i=0
while [ -s "$OUT/queue" ]; do
  u=$(head -1 "$OUT/queue"); sed -i '1d' "$OUT/queue"
  grep -Fxq "$u" "$OUT/dirs.txt" && continue
  resp=$(fetch "$u"); code=$(printf '%s' "$resp" | tail -1)
  body=$(printf '%s' "$resp" | sed '$d')
  if printf '%s' "$code" | grep -q '^200' && printf '%s' "$body" | grep -q '<pre>'; then
    echo "$u  [$code]  $(printf '%s' "$code" | awk '{print $2}')B" | tee -a "$OUT/dirs.txt"
    printf '%s' "$body" | grep -o 'href="[^"]*"' | sed 's/href="//;s/"$//' | while read -r h; do
      case "$h" in ../|'') continue;; esac
      case "$h" in
        */) echo "${u%/}/$h" >> "$OUT/queue" ;;
        *)  echo "${u%/}/$h" >> "$OUT/files.txt" ;;
      esac
    done
  else
    echo "[skip] $u  [$code]"
  fi
  i=$((i+1)); [ $i -gt 500 ] && { echo "[!] 上限 500 目录，停止"; break; }
done

sort -u "$OUT/files.txt" -o "$OUT/files.txt"
echo "[*] 文件清单: $(wc -l < "$OUT/files.txt") 条"
echo "[*] 抽样回读:"
head -5 "$OUT/files.txt" | while read -r f; do
  curl -sS --noproxy '*' -o /dev/null -w "%{http_code} %{size_download} %{content_type}  $f\n" "$f"
done

echo "[*] 软 404 对照（缺失文件应 404/19B，回退落地页则列举页才是唯一可信来源）:"
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$BASE/css/zzz12345.txt"