#!/usr/bin/env bash
# partnerapi.<brand>.com /GeoApi/GeoApi —— X-Forwarded-For 信任 → 地理归属伪造
# 用法: ./geoapi_xff_geo_spoof.sh partnerapi.example.com example.com
# 判据: ipAddress 逐字回显伪造值且 countryCode 随之变化

set -u
H="${1:?host, e.g. partnerapi.<brand>.com}"
BRAND="${2:?brand domain, e.g. <brand>.com}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
URL="https://$H/GeoApi/GeoApi"

nav=(-sS --http2 --noproxy '*' -H "User-Agent: $UA" \
     -H "Referer: https://$BRAND/" -H "Origin: https://$BRAND")

probe() { # $1=label $2=extra curl args...
  local label="$1"; shift
  local out code size
  out=$(curl "${nav[@]}" "$@" -o /tmp/geoapi.body -w '%{http_code} %{size_download}' "$URL" 2>/dev/null)
  code=${out%% *}; size=${out##* }
  printf '=== %-22s http=%s size=%s\n' "$label" "$code" "$size"
  python3 - <<'PY' 2>/dev/null || head -c 400 /tmp/geoapi.body
import json
try:
    d=json.load(open('/tmp/geoapi.body'))
    keys=('statusCode','ipAddress','countryCode','countryCode2','countryName','casinoEnabled')
    print({k:d.get(k) for k in keys if k in d})
except Exception:
    pass
PY
}

probe "01 基线(无XFF)"
probe "03 XFF=8.8.8.8"       -H 'X-Forwarded-For: 8.8.8.8'
probe "04 XFF=1.1.1.1,8.8.8.8' -H 'X-Forwarded-For: 1.1.1.1, 8.8.8.8'
probe "06 XFF=10.0.0.1(私网)" -H 'X-Forwarded-For: 10.0.0.1'

echo "=== 02 阴性对照 /GeoApi/Cms (期望 81B PHP catch-all)"
curl "${nav[@]}" -o /tmp/geoapi.neg -w 'http=%{http_code} size=%{size_download}\n' \
  "https://$H/GeoApi/Cms" 2>/dev/null
cat /tmp/geoapi.neg; echo

echo "=== 05 参数面阴性对照 ?ip=1.1.1.1 (期望 ipAddress 仍为真实出口)"
curl "${nav[@]}" -o /tmp/geoapi.q -w 'http=%{http_code} size=%{size_download}\n' \
  "$URL?ip=1.1.1.1" 2>/dev/null
head -c 400 /tmp/geoapi.q; echo