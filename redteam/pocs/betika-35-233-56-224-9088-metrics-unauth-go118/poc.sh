#!/usr/bin/env bash
# 裸 IP:9088 Go promhttp /metrics 未鉴权复现脚本
# 用法: ./metrics_9088_poc.sh [IP] [PORT]
#   例: ./metrics_9088_poc.sh 35.233.56.224 9088
# 说明: 明文 HTTP，无反代无 TLS；执行机有系统代理必须 --noproxy '*'
set -u
IP="${1:-35.233.56.224}"
PORT="${2:-9088}"
B="http://${IP}:${PORT}"
OUT="metrics_${PORT}.txt"

# ① 一发定性
echo "=== [1] GET /metrics ==="
curl -sS --noproxy '*' -D h.txt "${B}/metrics" -o "$OUT"
head -6 h.txt
wc -c "$OUT"

# ② 关键指标：版本指纹 + 容量/活跃度
echo "=== [2] key metrics ==="
grep -E '^go_info|^process_start_time_seconds|^process_cpu_seconds_total|^process_open_fds|^process_max_fds|^promhttp_metric_handler_requests_total' "$OUT"

# ③ 敏感性快筛：业务字段/内网段/凭据关键词（0 命中维持 low）
echo "=== [3] sensitivity grep ==="
n=$(grep -aicE 'msisdn|phone|transaction|account|balance|token|secret|password|dsn|url|10\.|192\.168\.|172\.' "$OUT")
echo "hits=$n"
[ "$n" -eq 0 ] && echo "[+] 仅 go_/process_/promhttp_ 指标，无业务字段" || echo "[!] 有命中，逐条人工确认后重定级"

# ④ 阳性对照：同端口根路径，确认是真实应用而非共享默认后端
echo "=== [4] positive control GET / ==="
curl -sS --noproxy '*' -w '\n%{http_code} %{size_download}B\n' "${B}/"

# ⑤ 边界：pprof / expvar / 健康 / 版本
echo "=== [5] boundary ==="
for p in health api version debug/pprof/ debug/vars 'debug/pprof/goroutine?debug=1'; do
  curl -sS --noproxy '*' -o /dev/null -w "/$p %{http_code} %{size_download}B\n" "${B}/${p}"
done

# 判据: 200 + content-type: text/plain; version=0.0.4 + go_info{version="go1.18"} 1
# 定级: 指标族仅 go_*/process_*/promhttp_* 且业务关键词 0 命中 -> low