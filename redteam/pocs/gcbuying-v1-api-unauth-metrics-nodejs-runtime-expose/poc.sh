#!/usr/bin/env bash
# gcbuying 登录后端主 API 未鉴权运维端点验证（finding 57 + 58 合并）
# 目标: https://v1.gcbuying.com   (零凭证)
# 用法: bash gcbuying_v1_metrics_unauth.sh [host]
set -u
HOST="${1:-v1.gcbuying.com}"
BASE="https://${HOST}"
CURL="curl -s -k --noproxy '*' -m 20"

echo "=== 1) /metrics 直接拉取（根路径，非 /reloadly/metrics） ==="
code=$($CURL -o metrics.txt -w '%{http_code}' "${BASE}/metrics")
echo "http=${code} size=$(wc -c < metrics.txt)"
head -3 metrics.txt

echo
echo "=== 2) Node 运行时指纹 ==="
grep -E '^nodejs_version_info' metrics.txt
grep -E '^process_start_time_seconds' metrics.txt | tail -1
grep -E '^# (HELP|TYPE) ' metrics.txt | head -40

echo
echo "=== 3) 同服务健康检查佐证（NestJS terminus） ==="
$CURL -i "${BASE}/health" | head -20

echo
echo "=== 4) 阴性对照：同主机其余路由应为真实 404 ==="
for p in /giftcards/status /auth/login /products/cards /reloadly/health; do
  c=$($CURL -o /dev/null -w '%{http_code}' "${BASE}${p}")
  echo "${p} -> ${c}"
done

echo
echo "=== 5) 变体兜底（404 时） ==="
for p in /metrics.json /api/metrics /v1/metrics /healthz /actuator/prometheus; do
  c=$($CURL -o /dev/null -w '%{http_code}' "${BASE}${p}")
  echo "${p} -> ${c}"
done

echo
echo "=== 6) 有 ffuf 时的补充枚举（只应命中 health/metrics） ==="
if command -v ffuf >/dev/null 2>&1; then
  ffuf -u "${BASE}/FUZZ" -w /usr/share/seclists/Discovery/Web-Content/common.txt \
       -fr 'Cannot GET|backend NotFound' -mc all -t 40 -s 2>/dev/null | head -40
else
  echo "ffuf 未安装，跳过"
fi

# ---- 判定 ----
# /metrics 200 且正文含 "# HELP" + nodejs_version_info  => 未鉴权指标成立
# /health  200 且 body 含 "status":"ok"                  => 同一服务，运维端点漏挂鉴权
# 其余路由 404 + {"message":"Cannot GET ..."}             => 阴性对照通过，暴露面仅这两条
# /metrics 401/403                                        => 已挂鉴权，判否
#
# 实测回显（2026-11-11, task#19 / finding 57 + 58）：
#   GET /metrics -> HTTP/2 200, text/plain; charset=utf-8; version=0.0.4, 8977~8983 B
#     nodejs_version_info{version="v22.23.4",major="22",minor="23",patch="4"} 1
#     process_start_time_seconds 1792844343
#     共 31 个 prom-client 默认指标（process_* / nodejs_*）
#   GET /health  -> HTTP/2 200, content-length 49, x-powered-by: Express
#     {"status":"ok","info":{},"error":{},"details":{}}
#   GET /giftcards/status | /auth/login | /products/cards | /reloadly/health -> 404
#     {"message":"Cannot GET /...","error":"Not Found","statusCode":404}
#   ffuf 77 词根路径枚举（-fr "Cannot GET|backend NotFound"）仅命中 health、metrics