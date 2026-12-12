#!/usr/bin/env bash
# 直连源站 IP，用 Host: 127.0.0.1 命中隐藏 server block 的 nginx stub_status
# 前置：能直连源站 80（不经 CDN）；Host 必须精确为 127.0.0.1

HOST="pgid.cn"                 # 真实域名，仅用于 --resolve / SNI
ORIGIN="154.64.248.11"         # 源站 IP
BASE="http://${HOST}"
CURL="curl -sS -i --noproxy * --resolve ${HOST}:80:${ORIGIN}"
UA='<ARTEX_UA>'
i=0
req() { i=$((i+1)); [ $((i%1)) -eq 0 ] && sleep 2; }   # 限速，串行 2s

echo "=== [0] 基线：正常 Host 访问 /nginx_status（对照，通常 404/主站页）==="
req; $CURL -A "$UA" "${BASE}/nginx_status" | head -8

echo "=== [1] Host: 127.0.0.1 命中隐藏 block ==="
req; $CURL -A "$UA" -H 'Host: 127.0.0.1' "${BASE}/nginx_status"
# 期望：HTTP/1.1 200 OK / Server: nginx / Content-Type: text/plain / Content-Length: 112
#        Active connections: 1
#        server accepts handled requests
#         186377 186377 495490
#        Reading: 0 Writing: 1 Waiting: 0

echo "=== [2] 3 秒后重取，确认计数递增（真实运行态）==="
sleep 3
req; $CURL -A "$UA" -H 'Host: 127.0.0.1' "${BASE}/nginx_status" | tail -4

echo "=== [3] 阴性对照：其它 Host 应全部 404 ==="
for h in localhost "$ORIGIN" "[::1]"; do
  req; echo "--- Host: $h"
  $CURL -A "$UA" -H "Host: $h" "${BASE}/nginx_status" | head -3
done
# 期望：404 / Content-Length: 548（统一主站 404），证明只认 server_name=127.0.0.1

echo "=== [4] 443 端口同请求（catch-all 应用 vhost，预期 404）==="
curl -sS -k -i --noproxy '*' --resolve ${HOST}:443:${ORIGIN} -A "$UA" \
  -H 'Host: 127.0.0.1' "https://${HOST}/nginx_status" | head -3

echo "=== [5] 该 block 上其它路径快速枚举（全部 404/146B，无面板无源码）==="
for p in / .env .git/config index.php favicon.ico robots.txt status.html \
         phpmyadmin database download static admin nginx_status/; do
  req; printf '%-14s ' "$p"
  $CURL -A "$UA" -H 'Host: 127.0.0.1' -o /dev/null -w '%{http_code} %{size_download}B\n' "${BASE}/${p}"
done
# 实测：/ → 200 58286B 宝塔「网站已停止」页；/nginx_status/ → 200 112B（location 前缀匹配，非目录）
#       其余 → 404 146B，md5 8eec510e57f5
exit 0