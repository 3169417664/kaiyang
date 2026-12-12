#!/usr/bin/env bash
# tokenstore.io /v1/verifications/_end OTP 校验行为探针
# 目标：证明 ① verification_key 错码不消费 ② 非标量 code 走独立类型门 406 id=0 ③ orders_id 维度 429 阈值≈5
# 前提：访客 Bearer 可用；一个 orders_id 只够跑约 5 发有效请求，需多单轮换
set -u

TOKEN="${TOKEN:-}"          # 主站前端 bundle 内置访客 Bearer（去掉 "Bearer " 前缀）
BASE="${BASE:-https://api.tokenstore.io}"
OID="${OID:-2415312}"       # 非自有 completed 订单号
EMAIL="${EMAIL:-probe@example.invalid}"
PROXY="${PROXY:-}"          # 例：http://127.0.0.1:17890 ；留空则直连（--noproxy '*'）

CURL=(curl -sk -m 30)
if [ -n "$PROXY" ]; then CURL+=(-x "$PROXY"); else CURL+=(--noproxy '*'); fi
AUTH="Authorization: Bearer ${TOKEN}"
JSON="Content-Type: application/json"

if [ -z "$TOKEN" ]; then echo "[!] 请先 export TOKEN=<前端访客Bearer>"; exit 1; fi

echo "=== 0) 基线：_start 换 key（第一因子零归属校验） ==="
START=$("${CURL[@]}" -X POST "$BASE/v1/verifications/_start" -H "$AUTH" -H "$JSON" \
  -d "{\"type\":\"show_serials\",\"email\":\"$EMAIL\",\"orders_id\":\"$OID\"}")
echo "$START"
KEY=$(printf '%s' "$START" | sed -n 's/.*"verification_key":"\([^"]*\)".*/\1/p')
if [ -z "$KEY" ]; then echo "[!] 未取到 verification_key，先排查 Bearer/订单号"; exit 2; fi

end() { # $1 = 原始 code JSON 片段（字符串需自带引号）
  "${CURL[@]}" -X POST "$BASE/v1/verifications/_end" -H "$AUTH" -H "$JSON" \
    -d "{\"type\":\"show_serials\",\"verification_key\":\"$KEY\",\"orders_id\":\"$OID\",\"code\":$1}"
  echo
}

echo "=== 1) key 复用性：同一 key 连打 3 次错码 ==="
echo "判据：三次逐字节同形 406 identifier=100001 = key 未被错码消费"
for c in 000000 111111 999999; do
  echo "--- code=\"$c\""
  end "\"$c\""
done

echo "=== 2) 类型门分叉：非标量 code ==="
echo "判据：406 {\"status\":406,\"message\":\"Invalid request.\",\"identifier\":0} 且 len≈144（含 translations.tr=\"Translation not found to identifier 0\"）"
echo "对照：上一段字符串错码为 406 identifier=100001 且 len>200 带完整双语 translations"
for c in true false 123456.0 1.23456e5 '["123456"]' '[123456]' '{"a":"123456"}'; do
  echo "--- code=$c"
  end "$c"
done

echo "=== 3) 429 阈值观察 ==="
echo "判据：累计第 6 次有效格式 _end 起返回 429 identifier=0 / \"Your request limit has been reached. Please try again later.\" / len=232"
echo "限速键=orders_id，换 key 无效；换 orders_id 或等窗口才能继续"
end '"123456"'