#!/usr/bin/env bash
# 用法: TARGET=https://custody.ex5.com SEG=nodes bash nextjs-dotpath-check.sh
# 注意: 仅用于授权测试
TARGET="${TARGET:?set TARGET, e.g. https://custody.ex5.com}"
SEG="${SEG:-nodes}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"

echo "[1] positive control (should be 307 to signin)"
curl -sk -A "$UA" -o /dev/null -w '%{http_code} %{redirect_url}\n' "$TARGET/$SEG/1"

echo "[2] dotted suffix (expect 200 + RSC business data)"
curl -sk -A "$UA" -o "/tmp/$SEG-1.json.html" -w '%{http_code} %{size_download}\n' "$TARGET/$SEG/1.json"
grep -o 'initialAlerts.\{0,800\}' "/tmp/$SEG-1.json.html" || echo "(no initialAlerts; grep other props: wallet|balance|amount|txid)"

echo "[3] negative control (expect 404)"
curl -sk -A "$UA" -o /dev/null -w '%{http_code} %{size_download}\n' "$TARGET/zz-random-9f3a/1.json"

echo "[4] id boundary (both 200 => layout-level prefetch, not entity read)"
for id in 0 65535; do
  curl -sk -A "$UA" -o /dev/null -w "$id -> %{http_code} %{size_download}\n" "$TARGET/$SEG/$id.json"
done

echo "[5] API dot-suffix must NOT be assumed to bypass (expect still 307 on protected prefixes)"
curl -sk -A "$UA" -o /dev/null -w '%{http_code} %{redirect_url}\n' "$TARGET/api/users.json"
