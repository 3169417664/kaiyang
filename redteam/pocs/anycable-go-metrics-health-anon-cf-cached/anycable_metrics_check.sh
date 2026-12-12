#!/usr/bin/env bash
# AnyCable-Go /metrics + /health 未鉴权匿名可读判定（Cloudflare 前置）
# 用法: HOST=stream.example.com bash anycable_metrics_check.sh
# 铁律: 有系统/TUN 代理时必须 --noproxy '*'，否则结论全是代理页
set -u
HOST="${HOST:?请设置 HOST=<实时服务域名>}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"

echo "=== [1] /metrics 指标端点 ==="
curl -sS --noproxy '*' -A "$UA" -D headers_metrics.txt \
     "https://$HOST/metrics" -o metrics.txt -w 'code=%{http_code} size=%{size_download}\n'
grep -iE '^(HTTP/|content-type|cf-cache-status|age|server|cache-control)' headers_metrics.txt
echo "-- 关键指标 --"
grep -E 'anycable_go_(failed_auths_total|clients_num|goroutines_num|mem_sys_bytes|rpc_calls_total|connected_clients_num)' metrics.txt || echo "(未见 anycable_go_* 指标，可能不是 AnyCable-Go)"

echo
echo "=== [2] /health 存活探针（确认服务身份）==="
curl -sS --noproxy '*' -A "$UA" -w '\ncode=%{http_code}\n' "https://$HOST/health"

echo
echo "=== [3] 阴性对照：根路径应 404（Go 服务），说明不是 SPA 回落 ==="
curl -sS --noproxy '*' -A "$UA" -o /dev/null -w "GET /  code=%{http_code}\n" "https://$HOST/"
for p in /ws /rpc /sse /v1 /v1/ws; do
  curl -sS --noproxy '*' -A "$UA" -o /dev/null -w "GET $p  code=%{http_code}\n" "https://$HOST$p"
done

echo
echo "=== [4] 应用层鉴权对照：WebSocket 握手应 101 后被拒 ==="
# 用 curl 观察 101 + 服务端 JSON 拒绝消息（无头 curl 下可能只拿到 101 与首帧）
curl -sS --noproxy '*' -i -N --max-time 8 "https://$HOST/v1" \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
  -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' | head -40
# 期望: HTTP/2 101（或 101 Switching Protocols）→ {"message":"access control validation, invalid API key"} / {"type":"disconnect","reason":"unauthorized"}

echo
echo "=== 判读 ==="
echo "成立: /metrics 200 + text/plain + anycable_go_* 指标齐全，且 cf-cache-status: HIT / Age>0（长期公开）"
echo "     并且 /health 200（AnyCable-Go 经典回显 stayin' alive），WebSocket 端点有 API key 鉴权 → 属 /metrics 漏装配，severity=low"
echo "不成立: /metrics 401/403，或 / 返回 SPA HTML 且 /metrics 也为 HTML（SPA 回落，非真实指标）"
echo "失败首查: 是否忘了 --noproxy '*'；是否被 CF 挑战；是否指标在 /metrics/ /prometheus /healthz"
