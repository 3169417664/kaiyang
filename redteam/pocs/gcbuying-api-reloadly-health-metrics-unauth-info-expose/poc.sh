#!/usr/bin/env bash
# gcbuying.com Reloadly 出码微服务 未鉴权运维端点验证
# 目标: https://api.gcbuying.com   (零凭证)
# 用法: bash gcbuying_reloadly_unauth.sh [host]
set -u
HOST="${1:-api.gcbuying.com}"
BASE="https://${HOST}"
CURL="curl -sk --noproxy '*' -m 20"

echo "=== 1) /reloadly/health (期望 200 + mongo/redis 状态) ==="
$CURL -i "${BASE}/reloadly/health" | head -40

echo
echo "=== 2) /reloadly/metrics (期望 200 + Prometheus 文本) ==="
$CURL "${BASE}/reloadly/metrics" -o reloadly_metrics.txt
echo "http=$( $CURL -o /dev/null -w '%{http_code}' "${BASE}/reloadly/metrics" ) size=$(wc -c < reloadly_metrics.txt )"
head -5 reloadly_metrics.txt
echo "--- 关键指标族 ---"
grep -E '^# (HELP|TYPE) (process_|nodejs_|mongo|redis|http_)' reloadly_metrics.txt | head -40

echo
echo "=== 3) 反证: /reloadly/giftcards/status 无 token 应 401 ==="
$CURL -i "${BASE}/reloadly/giftcards/status" | head -20

echo
echo "=== 4) 变体探测 (404 时兜底) ==="
for p in /reloadly/healthz /reloadly/metrics.json /reloadly/ping /reloadly; do
  code=$($CURL -o /dev/null -w '%{http_code}' "${BASE}${p}")
  echo "${p} -> ${code}"
done

# ---- 判定 ----
# health 200 且 body 含 "mongo" / "redis"  => 未鉴权健康检查成立
# metrics 200 且首行含 "# HELP"           => 未鉴权指标成立
# giftcards/status 401                    => 反证：业务路由有鉴权，暴露属运维端点漏挂