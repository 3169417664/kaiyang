#!/usr/bin/env bash
# Omnissa Workspace ONE UEM / VMware AirWatch 控制台
#   /API/help + /API/help/Docs/{systemv1,systemv2,mdmv1,mdmv2} 匿名泄露
#   → API Explorer 页面（含精确产品版本）+ 全量 OpenAPI 规格
# 用法: bash uem_api_help_unauth.sh https://<UEM-CONSOLE>
# 说明: 全程只读 GET，零 Cookie / 零 Authorization；本机代理环境务必 --noproxy '*'
set -u
HOST="${1:?usage: $0 https://<uem-console>}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
CURL=(curl -sk --noproxy '*' -m 25 -A "$UA")
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

echo "== 1) API Explorer 首页 /API/help"
"${CURL[@]}" -o "$TMP/help.html" \
  -w 'HTTP=%{http_code} type=%{content_type} size=%{size_download}\n' \
  "$HOST/API/help"
if grep -qi 'Workspace ONE UEM API Explorer' "$TMP/help.html" 2>/dev/null; then
  echo "  [HIT] 正文含 'Workspace ONE UEM API Explorer'"
else
  echo "  [MISS] 未见 Explorer 字样（被拦截/已关闭/路径大小写不对）"
fi
echo -n '  version: '
grep -oiE '20[0-9]{2}\.[0-9]+\.[0-9]+\.[0-9]+' "$TMP/help.html" 2>/dev/null | sort -u | tr '\n' ' '; echo
echo -n '  spec entries: '
grep -oiE 'Docs/(system|mdm)v[12]' "$TMP/help.html" 2>/dev/null | sort -u | tr '\n' ' '; echo

echo
echo "== 2) 全量 OpenAPI 规格"
for d in systemv1 systemv2 mdmv1 mdmv2; do
  "${CURL[@]}" -o "$TMP/spec_$d.json" \
    -w "  $d  HTTP=%{http_code} type=%{content_type} size=%{size_download}" \
    "$HOST/API/help/Docs/$d"
  python3 - "$TMP/spec_$d.json" <<'PY' 2>/dev/null || echo "  (json 解析失败)"
import json,sys
try:
    d=json.load(open(sys.argv[1]))
    print(f"  paths={len(d.get('paths',{}))} defs={len(d.get('definitions',d.get('components',{}).get('schemas',{})) or {})} title={d.get('info',{}).get('title','')}")
except Exception:
    print("  (not json)")
PY
done

echo
echo "== 3) 对照：业务 API 应仍为 401 AirWatchFaultContract/1003"
"${CURL[@]}" -o "$TMP/info.xml" -w '  /API/system/info  HTTP=%{http_code} type=%{content_type}\n' \
  "$HOST/API/system/info"
grep -o '<ErrorCode>[^<]*</ErrorCode>' "$TMP/info.xml" 2>/dev/null | head -1 | sed 's/^/  /'

echo
echo "== 结论模板"
echo "  /API/help=200+Explorer 且 Docs/*=200+json 且 /API/system/info=401/1003"
echo "  → 文档面独立未授权暴露（版本情报 + 攻击面地图），不构成数据读取"