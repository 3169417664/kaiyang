#!/bin/bash
# 适用：/api/v1/events 类 SSE 端点是否跨用户广播 —— 4 发证否打法（只读订阅，不发事件）
H=https://api-smartmoney.yjtech.xyz
JWT=$(tr -d '\r\n' < jwt.txt)
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

# 发0 反例：Bearer 头无效，回「Event stream token is required」
curl -sS -N --max-time 10 -H "Authorization: Bearer $JWT" -H 'Accept: text/event-stream' \
  -A "$UA" "$H/api/v1/events"

# 发1 正解信道：query token，抓 15s 原始帧
curl -sS -N --max-time 15 -H 'Accept: text/event-stream' -A "$UA" \
  "$H/api/v1/events?token=$JWT" -o sse15.body -w '[HTTP=%{http_code} t=%{time_total} bytes=%{size_download}]\n'

# 发2 长抓 40s：测心跳间隔 + 是否出现他人 event
curl -sS -N --max-time 40 -H 'Accept: text/event-stream' -A "$UA" \
  "$H/api/v1/events?token=$JWT" -o sse40.body -w '[HTTP=%{http_code} t=%{time_total} bytes=%{size_download}]\n'

# 发3 零鉴权对照：期望被拒（但注意 HTTP 仍 200）
curl -sS -N --max-time 12 -H 'Accept: text/event-stream' -A "$UA" "$H/api/v1/events"

# 发4 频道可控性：追加 userId=<他人钱包> 看是否被诱导
curl -sS -N --max-time 20 -H 'Accept: text/event-stream' -A "$UA" \
  "$H/api/v1/events?token=$JWT&userId=<OTHER_WALLET_ADDR>"; 

# 判据（三条全阴才算证否）
grep -Ei 'alertId|signalId|wallet|<OTHER_WALLET_ADDR>|5wpvCAWG' sse15.body sse40.body
grep '^event:' sse40.body | sort | uniq -c        # 期望只有 system.heartbeat
grep -o '"serverTime":"[^"]*"' sse40.body         # 差值 = 心跳间隔
grep -o '"userId":"[^"]*"' sse40.body | sort -u   # 期望恒等于自身 JWT.sub

# 实测结果：3× system.heartbeat / 15.00s / userId 恒为自身 / 判据串零命中 → 封该轴