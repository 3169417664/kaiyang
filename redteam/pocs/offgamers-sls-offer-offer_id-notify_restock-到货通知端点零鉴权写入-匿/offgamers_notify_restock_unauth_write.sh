#!/usr/bin/env bash
# OffGamers sls /offer/{offer_id}/notify_restock 零鉴权写入（到货通知）
# 用法: OFFER_ID=<真实offer_id> [EMAIL=<一次性邮箱>] bash offgamers_notify_restock_unauth_write.sh
# 前置：零 Cookie / 零 Authorization；有系统代理必须 --noproxy '*'
set -u
BASE=${BASE:-https://sls.offgamers.com}
OFFER_ID=${OFFER_ID:-}
EMAIL=${EMAIL:-zzq_probe@example.com}
UID_FAKE=${UID_FAKE:-zzq-invalid-user}
C=(--noproxy '*' -sS)

[ -z "$OFFER_ID" ] && { echo "need OFFER_ID"; exit 1; }

echo "== [1] 基线：空 body 应 400 业务错误（不是 401/403） =="
curl "${C[@]}" -X POST -H 'Content-Type: application/json' \
  "$BASE/offer/$OFFER_ID/notify_restock?z=$(date +%s%N)" -d '{}'
echo

echo "== [2] 零鉴权写入（判据：200 code2000 + 服务端生成 created_at） =="
BODY=$(printf '{"user_id":"%s","user_email":"%s","language":"en"}' "$UID_FAKE" "$EMAIL")
for i in 1 2; do
  curl "${C[@]}" -X POST -H 'Content-Type: application/json' \
    "$BASE/offer/$OFFER_ID/notify_restock?z=$(date +%s%N)" -d "$BODY" \
    -D h$i.txt -o b$i.json
  grep -iE '^(HTTP|x-cache)' h$i.txt
  cat b$i.json; echo
  sleep 13
done
# 两次 created_at 不同 => 服务端每次生成（真落库、无幂等/去重）

echo "== [3] 字段零校验 / CRLF =="
CRLF_BODY=$(printf '{"user_id":"zzq-invalid-user","user_email":"%s\\r\\nBcc: %s","language":"en"}' "$EMAIL" "$EMAIL")
curl "${C[@]}" -X POST -H 'Content-Type: application/json' \
  "$BASE/offer/$OFFER_ID/notify_restock?z=$(date +%s%N)" -d "$CRLF_BODY"
echo

echo "== [4] 对照：不存在的 offer 应 404（排除统一兜底） =="
curl "${C[@]}" -X POST -H 'Content-Type: application/json' \
  "$BASE/offer/zzqNONEXIST999/notify_restock" -d "$BODY"
echo

# 取真实 offer_id（售罄即可）：
# curl -sS --noproxy '*' -G "$BASE/offer/search/lite" \
#   --data-urlencode 'service_id=<uuid>' --data-urlencode 'brand_id=<uuid>' \
#   --data-urlencode 'region_id=<uuid>' --data-urlencode 'country=us' \
#   --data-urlencode 'currency=USD' --data-urlencode 'z=<uniq>'
# 说明：未观测到补货邮件投递（售罄商品只在补货时发信），报告只主张匿名写入成立。