#!/usr/bin/env bash
# X(Twitter) webhook CRC 签名预言机 → 伪造任意事件
# 判据：① CRC 端点公开回 HMAC；② 用该签名的 POST 返回业务 200；③ 换 body 的同签名返回 401（阴性对照）
BASE='https://panews-newsflash-staging-admin.panews.workers.dev'
EP="$BASE/webhooks/x/activity"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 0) 基线：确认端点存在（无签名 POST 应被拒）
curl -sS --noproxy '*' -i -m 25 -A "$UA" -X POST "$EP" \
  -H 'Content-Type: application/json' \
  --data-binary '{"for_user_id":"1","tweet_create_events":[]}'
# 期望：HTTP 401 {"error":{"code":"X_SIGNATURE_INVALID",...}}

# 1) 预言机：任意探测串 → HMAC-SHA256(consumer_secret, 该串)
PROBE='PA-PROBE-16780'
curl -sS --noproxy '*' -i -m 25 -A "$UA" "$EP?crc_token=$PROBE"
# 期望：HTTP 200 {"response_token":"sha256=<base64>"}

# 2) 用预言机签名为任意 body 取签名（body 必须与探测串逐字节一致 → 这里就探测串本身）
SIG=$(curl -sS --noproxy '*' -m 25 -A "$UA" "$EP?crc_token=$PROBE" \
      | sed -n 's/.*"response_token":"\(sha256=[^"]*\)".*/\1/p')
echo "SIG=$SIG"

# 3) 伪造 POST：同 body + 同签名 → 进入业务处理层
curl -sS --noproxy '*' -i -m 25 -A "$UA" -X POST "$EP" \
  -H 'Content-Type: application/json' \
  -H "X-Twitter-Webhooks-Signature: $SIG" \
  --data-binary "$PROBE"
# 期望：HTTP 200 {"received":false,"disposition":"ignored"}
#   （mock/disabled 集成下为 received=false；live 集成会落库为伪造事件）

# 4) 阴性对照：同签名 + 不同 body → 必须 401，否则说明验签没执行
curl -sS --noproxy '*' -i -m 25 -A "$UA" -X POST "$EP" \
  -H 'Content-Type: application/json' \
  -H "X-Twitter-Webhooks-Signature: $SIG" \
  --data-binary 'PA-PROBE-DIFFERENT'
# 期望：HTTP 401 {"error":{"code":"X_SIGNATURE_INVALID","message":"X 签名无效"}}

# 5) 上限探测：crc_token 2048 可签，2049 拒
python3 - <<'PY'
import urllib.request, base64
BASE='https://panews-newsflash-staging-admin.panews.workers.dev/webhooks/x/activity'
for n in (2048, 2049):
    u=BASE+'?crc_token='+'A'*n
    try:
        print(n, urllib.request.urlopen(u, timeout=25).status)
    except Exception as e:
        print(n, e)
PY
# 期望：2048 → 200，2049 → 400 X_INVALID_CRC
