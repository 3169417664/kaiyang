#!/usr/bin/env bash
# /pledge HTTPS→HTTP 302 协议降级 + Location 主机名由 Host 派生 判定脚本
# 用法: ./ai_smart_pledge_302_downgrade.sh <HOST> [同区另一子域] [源站IP]
# 例:   ./ai_smart_pledge_302_downgrade.sh sat.ai-smart.io sat-stake.ai-smart.io 192.238.254.20
# 注意: 全程不跟随跳转(-L)，不访问 Location 指向的外域。
set -u
HOST="${1:?usage: $0 <HOST> [peer-subdomain] [origin-ip]}"
PEER="${2:-}"
ORIGIN="${3:-}"
UA="${ARTEX_UA:-Mozilla/5.0 (compatible; sec-check)}"
C="curl -sS --noproxy '*' -D - -o /dev/null -A $UA"

echo "=== [1] baseline: HTTPS -> 302 http:// ? ==="
$C "https://$HOST/pledge"

echo
echo "=== [2] forwarded-proto headers ignored? ==="
$C "https://$HOST/pledge" \
   -H 'X-Forwarded-Proto: https' -H 'X-Forwarded-Ssl: on' \
   -H 'Forwarded: host=marker-abc123.invalid;proto=https'

echo
echo "=== [3] Location host derived from request Host ? ==="
if [ -n "$PEER" ]; then
  # TLS SNI 仍为 $HOST（URL 不变），只改 Host 头
  $C "https://$HOST/pledge" -H "Host: $PEER"
fi

echo
echo "=== [4a] arbitrary Host at edge (expect CF 403) ==="
$C "https://$HOST/pledge" -H 'Host: marker-abc123.invalid'

echo
echo "=== [4b] arbitrary Host directly at origin (expect nginx 404 default vhost) ==="
if [ -n "$ORIGIN" ]; then
  curl -sS --noproxy '*' -D - -o /dev/null \
       "http://$ORIGIN/pledge" -H 'Host: random.invalid'
fi

echo
echo "=== [5] where does the downgraded target land? (no follow) ==="
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
     "http://$HOST/pledge/"

# 判据速查
# [1] 302 + location: http://<HOST>/pledge/ + cf-cache-status: DYNAMIC   -> 降级成立且不被 CDN 缓存
# [2] location 仍为 http://<HOST>/...                                     -> origin 不采信 forwarded-proto
# [3] location 主机名随 Host 变化                                          -> 主机名由请求 Host 派生
# [4a] HTTP/2 403 server: cloudflare                                      -> 边缘阻断非本区 Host
# [4b] HTTP/1.1 404 Server: nginx                                         -> 源站无通配 vhost
# [5] 404 + Spring Boot JSON body                                          -> 降级落点无内容，凭据泄漏面为零
