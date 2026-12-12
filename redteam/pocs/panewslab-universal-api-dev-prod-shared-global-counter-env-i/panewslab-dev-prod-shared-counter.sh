#!/usr/bin/env bash
# 判型脚本：dev 后端与生产是否共享全局状态（环境隔离缺失）
# 用法: bash panewslab-dev-prod-shared-counter.sh <PROD_HOST> <DEV_HOST> <PATH> <KEY>
# 例:   bash panewslab-dev-prod-shared-counter.sh universal-api.panewslab.com \
#         universal-api-dev.panewslab.com /features/daily-trading-vote buy
#
# 注意：执行机若有系统代理，必须 --noproxy '*'（否则拿到代理页/缓存 → 假 200、假同步）
#      写入通常不可逆（只增计数器无递减接口），确认授权后再执行第 2 步。

set -u
P="${1:?prod host}"; D="${2:?dev host}"; U="${3:?path like /features/daily-trading-vote}"; K="${4:?key like buy}"
CURL="curl -sS --noproxy '*' --max-time 15"

echo "== 0) 基线（同一时刻，双方应一致）=="
PROD0=$($CURL "https://$P$U"); echo "prod: $PROD0"
DEV0=$($CURL "https://$D$U");  echo "dev : $DEV0"
sleep 1

echo "== 1) dev 主机匿名写入（最小步长 +1）=="
W=$($CURL -X PUT "https://$D$U" -H 'Content-Type: application/json' --data "\"$K\"" -w '\n%{http_code}')
echo "write: $W"

echo "== 2) 回读生产（关键判据：必须相对基线 +1）=="
sleep 2
PROD1=$($CURL "https://$P$U"); echo "prod: $PROD1"
DEV1=$($CURL "https://$D$U");  echo "dev : $DEV1"

echo "== 3) 分区对照（内容是否隔离）=="
echo "dev  events/side : $($CURL "https://$D/events/side"      | head -c 300)"
echo "prod events/side : $($CURL "https://$P/events/side"      | head -c 300)"
echo "dev  notifications: $($CURL "https://$D/notifications"   | head -c 300)"
echo "prod notifications: $($CURL "https://$P/notifications"   | head -c 300)"

echo
echo "[判定] prod 读数相对基线 +1 且 dev 同步 ⇒ 环境隔离缺失成立"
echo "       仅 dev 变、prod 不变 ⇒ 隔离正常（证伪）"
echo "       双方均未变 / 写入被 401-403 拦 ⇒ 本条不适用，换端点"