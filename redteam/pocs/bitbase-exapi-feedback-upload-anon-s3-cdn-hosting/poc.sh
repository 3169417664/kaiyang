#!/usr/bin/env bash
# bitbase /exapi 匿名图片上传 -> 生产 S3 -> static.bitbase.com 公网托管（验证脚本）
# 用法: bash bitbase_exapi_feedback_upload.sh https://www.bitbase.com
set -u
H="${1:-https://www.bitbase.com}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(curl -sS -m 30 --noproxy '*' -A "$UA")

printf 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8AAAwB/gAL/9kHqAAAAAElFTkSuQmCC' | base64 -d > probe.png

echo "== [1] anon upload via /exapi"
RES=$("${C[@]}" -F 'file=@probe.png;type=image/png' "$H/exapi/user/public/feedback/upload")
echo "$RES"
URL=$(printf '%s' "$RES" | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"][0])' 2>/dev/null)
[ -z "${URL:-}" ] && { echo "upload failed, stop"; exit 1; }

echo "== [2] anon read back $URL"
"${C[@]}" -D hdr.txt -o got.png "$URL"
grep -Ei '^(HTTP|content-type|server|x-cache|x-content-type-options|content-length)' hdr.txt
sha256sum probe.png got.png

echo "== [3] contrast /acapi (expect 401 Token expire.)"
"${C[@]}" -F 'file=@probe.png;type=image/png' "$H/acapi/user/public/feedback/upload"; echo

echo "== [4] content-type boundary (expect UC_SERVICE_USER_FILE_TYPE_ERROR)"
printf '<script>alert(1)</script>' > x.txt
"${C[@]}" -F 'file=@x.txt;type=text/plain' "$H/exapi/user/public/feedback/upload"; echo
printf '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>' > x.svg
"${C[@]}" -F 'file=@x.svg;type=image/svg+xml' "$H/exapi/user/public/feedback/upload"; echo