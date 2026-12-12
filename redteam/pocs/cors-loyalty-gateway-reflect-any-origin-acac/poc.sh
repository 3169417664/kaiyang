#!/usr/bin/env bash
# CORS 任意 Origin 逐字反射 + Allow-Credentials:true 判定（网关 /loyalty-gateway 型）
# 用法: ./cors_loyalty_gateway_check.sh <api-gateway-host> [prefix] [evil-origin]
# 例:   ./cors_loyalty_gateway_check.sh api-gateway.example.mk /loyalty-gateway https://artex-evil.example
set -u
H=${1:?usage: $0 <host> [prefix] [evil-origin]}
P=${2:-/loyalty-gateway}
EVIL=${3:-https://artex-evil.example}
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'
URL="https://$H$P/auth/login"
C='curl -sk --noproxy * --max-time 20'

hdr() { grep -iE '^(HTTP/|access-control-|server:|content-type:)' | tr -d '\r'; }

echo "== [1] 预检 OPTIONS  Origin: $EVIL"
$C -D - -o /dev/null -X OPTIONS -H "User-Agent: $UA" \
    -H "Origin: $EVIL" -H 'Access-Control-Request-Method: POST' \
    -H 'Access-Control-Request-Headers: authorization,userid' "$URL" | hdr
sleep 3

echo "== [2] 普通 GET（排除只有预检放行）"
$C -D /tmp/cors_body_$$.txt -o /tmp/cors_body_$$.body -H "User-Agent: $UA" -H "Origin: $EVIL" "$URL" | hdr
head -c 300 /tmp/cors_body_$$.body; echo
grep -o 'HttpRequestMethodNotSupportedException' /tmp/cors_body_$$.body >/dev/null \
  && echo "[!] 上游 Spring 堆栈回显 => 命中真实应用（同时是信息泄露）"
sleep 3

echo "== [3] null Origin 变体"
$C -D - -o /dev/null -X OPTIONS -H 'Origin: null' \
    -H 'Access-Control-Request-Method: POST' "$URL" | hdr
sleep 3

echo "== [4] 同族对照（另一台网关，应只回 * 且无 ACAC）"
echo "  手动执行: curl -sk --noproxy '*' -D - -o /dev/null -X OPTIONS -H 'Origin: $EVIL' -H 'Access-Control-Request-Method: POST' https://<other-gateway>/<same-prefix>/auth/login"

echo
echo "== 判据 =="
echo "  成立: allow-origin 逐字 == $EVIL 且 allow-credentials: true（步骤1/2/3 一致）"
echo "  假阳性来源: 走着系统代理被改写 / 只看 OPTIONS / 打到 CF 403 拦截页"