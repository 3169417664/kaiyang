#!/usr/bin/env bash
# 源站直连探测 Node.js 未授权 /metrics + /api/health
# 用法: ORIGIN_IP=98.98.65.50 HOST=www.sabaplay888.com bash prom_metrics_unauth_probe.sh
# 说明：--resolve 把业务域名钉到源站 IP，绕过 CDN 地域闸门；-k 因源站证书 CN 不匹配；--noproxy '*' 防本机代理污染
set -u
ORIGIN_IP="${ORIGIN_IP:?set ORIGIN_IP}"
HOST="${HOST:?set HOST}"
OUT="${OUT:-./metrics.txt}"

echo "===== [0] 经 CDN 的阴性对照（预期 307 / 地域拦截 或 403） ====="
curl -sk --noproxy '*' -D - -o /dev/null "https://${HOST}/metrics" | sed -n '1p;/^[Ll]ocation:/p'

echo; echo "===== [1] 源站直连 /metrics ====="
curl -sk --noproxy '*' -D ./_h -o "$OUT" \
  --resolve "${HOST}:443:${ORIGIN_IP}" "https://${HOST}/metrics"
sed -n '1p;/[Cc]ontent-[Tt]ype/p' ./_h
echo "size: $(wc -c < "$OUT") bytes, lines: $(wc -l < "$OUT")"

echo; echo "===== [2] 指标判据（prom-client 默认注册表） ====="
grep -E '^(nodejs_version_info|nodejs_heap_size_used_bytes|nodejs_external_memory_bytes|process_resident_memory_bytes|process_start_time_seconds|process_cpu_seconds_total)' "$OUT" | head -20

echo; echo "===== [3] /api/health ====="
curl -sk --noproxy '*' -w '\nHTTP %{http_code} | %{content_type} | %{size_download}B\n' \
  --resolve "${HOST}:443:${ORIGIN_IP}" "https://${HOST}/api/health"

echo; echo "===== [4] 假阳性排除 ====="
for p in /metrics /swagger/index.html /.env /appsettings.json; do
  printf '%-22s ' "$p"
  curl -sk --noproxy '*' -o /dev/null -w 'HTTP %{http_code} | %{content_type} | %{size_download}B\n' \
    --resolve "${HOST}:443:${ORIGIN_IP}" "https://${HOST}${p}"
done
echo "提示：/metrics 若返回 text/html 且长度≈首页 = SPA fallback，不是指标面；"
echo "      /swagger/index.html 与 SPA 404 同长同型 = 后端未暴露 Swagger。"

# 典型结果（本环境实测）：
# [1] HTTP/1.1 200 | text/plain | 6650 bytes / 149 lines
# [2] nodejs_version_info{version="v18.20.8",major="18",minor="20",patch="8"} 1
#     nodejs_heap_size_used_bytes 17131496
#     process_resident_memory_bytes 75153408
#     process_start_time_seconds 1777985876
# [3] HTTP 200 | application/json | {"status":"OK!"}
# [0] 经 CDN: HTTP/1.1 307 -> /error/region-blocked