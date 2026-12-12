#!/usr/bin/env bash
# 自研 /api/custody/* 代理：鉴权前解析 Cookie 与路径段 -> 未捕获异常 500
# 用法: TARGET=https://host bash custody_api_proxy_pre_auth_parse_500.sh
# 只做只读验证，不写任何数据。
set -u
TARGET="${TARGET:?set TARGET=https://host}"
UA="${UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
EP="${EP:-/api/custody/health}"
COOKIE_NAME="${COOKIE_NAME:-__Secure-next-auth.callback-url}"

probe() { # $1=label, 其余为 curl 参数
  local label="$1"; shift
  local body hdr cl
  body=$(mktemp); hdr=$(mktemp)
  printf '%-52s -> ' "$label"
  curl -sS --path-as-is -A "$UA" -D "$hdr" -o "$body" \
    -w '%{http_code} %{size_download}B' "$@"
  cl=$(awk 'BEGIN{IGNORECASE=1}/^content-length:/{gsub(/\r/,"");print $2}' "$hdr" | tail -1)
  printf '  cl=%s  body=[%s]\n' "${cl:-NA}" "$(head -c 64 "$body" | tr '\0' ' ')"
  rm -f "$body" "$hdr"
}

echo "== 0) 基线（应 401 / 24B / {\"error\":\"Unauthorized\"}） =="
probe "baseline $EP" "$TARGET$EP"

echo "== 1) Cookie 分支：鉴权前 new URL(cookie) 抛异常（应 500 / cl:0 空体） =="
probe "cookie ${COOKIE_NAME}=x" \
  -H "Cookie: ${COOKIE_NAME}=x" "$TARGET$EP"

echo "== 2) 对照：可解析值不应崩溃、也不应改变 401（排除 SSRF/重定向） =="
probe "cookie=...=https://example.com/" \
  -H "Cookie: ${COOKIE_NAME}=https://example.com/" "$TARGET$EP"
probe "cookie=...=http://169.254.169.254/" \
  -H "Cookie: ${COOKIE_NAME}=http://169.254.169.254/" "$TARGET$EP"

echo "== 3) 路径分支：单段 decodeURIComponent(%FF) 抛 URIError（应 500 / 21B 纯文本） =="
probe "path /api/custody/%FF" "$TARGET/api/custody/%FF"

echo "== 4) 反证：两段路径 /alerts/%FF 应 404（说明是按段解码） =="
probe "path /api/custody/alerts/%FF" "$TARGET/api/custody/alerts/%FF"

echo "== 5) 同一 handler 复用：POST /node-action =="
probe "POST node-action baseline" -X POST "$TARGET/api/custody/node-action"
probe "POST node-action + cookie=x" \
  -X POST -H "Cookie: ${COOKIE_NAME}=x" "$TARGET/api/custody/node-action"

echo
echo "判定：基线 401/24B；cookie=x -> 500/cl:0；/api/custody/%FF -> 500/21B；"
echo "      /api/custody/alerts/%FF -> 404；POST node-action 同 cookie -> 500/0B。"
echo "      合法绝对 URL 全部 401/24B => 仅未捕获异常，无 SSRF/开放重定向。"
