#!/usr/bin/env bash
# 白标合约平台 futures-market 提醒设置接口未授权 CRUD 验证
# 用法: bash reminder_unauth_crud.sh https://www.astx.io /futures/fapi/market
set -u
BASE="${1:-https://www.astx.io}"; PFX="${2:-/futures/fapi/market}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'
U=$(( (RANDOM<<20) + RANDOM ))            # 随机 userId，避免碰真实用户
CURL=(curl -sS -m 20 --noproxy '*' -H "User-Agent: $UA")

echo "== [0] 取匿名文档确认路径存在"
"${CURL[@]}" -o docs.json -w '%{http_code} %{size_download}\n' "$BASE$PFX/v3/api-docs"

echo "== [1] 基线：随机 userId 应为 null"
"${CURL[@]}" -w ' [%{http_code}]\n' "$BASE$PFX/v1/public/event/reminder/settings/user/$U"

echo "== [2] 无凭据创建"
"${CURL[@]}" -X POST -H 'Content-Type: application/json' \
  -d "{\"userId\":$U,\"tenantId\":1,\"openingReminderEnabled\":true,\"openingReminderMinutes\":17}" \
  -w ' [%{http_code}]\n' "$BASE$PFX/v1/public/event/reminder/settings/create"

echo "== [3] 读回（拿 id，验证写入生效）"
R=$("${CURL[@]}" "$BASE$PFX/v1/public/event/reminder/settings/user/$U"); echo "$R"
ID=$(printf '%s' "$R" | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["id"])' 2>/dev/null)
[ -z "${ID:-}" ] && { echo "创建未生效，停止"; exit 1; }

echo "== [4] 无凭据更新（必须带 id）"
"${CURL[@]}" -X POST -H 'Content-Type: application/json' \
  -d "{\"id\":$ID,\"userId\":$U,\"tenantId\":1,\"openingReminderEnabled\":false,\"openingReminderMinutes\":55,\"closingReminderEnabled\":true,\"closingReminderMinutes\":9}" \
  -w ' [%{http_code}]\n' "$BASE$PFX/v1/public/event/reminder/settings/update"
"${CURL[@]}" "$BASE$PFX/v1/public/event/reminder/settings/user/$U"; echo

echo "== [5] 无凭据删除并清理"
"${CURL[@]}" -X DELETE -w ' [%{http_code}]\n' "$BASE$PFX/v1/public/event/reminder/settings/user/$U"
"${CURL[@]}" "$BASE$PFX/v1/public/event/reminder/settings/user/$U"; echo

echo "== [6] 用户枚举（只读，抽样 1..20）"
for u in $(seq 1 20); do
  d=$("${CURL[@]}" "$BASE$PFX/v1/public/event/reminder/settings/user/$u")
  printf '%s %s\n' "$u" "$d"
  sleep 0.2
done
# 判据：GET 返回 code=0 且 data 非空 => 真实用户；data:null => 不存在（存在性 oracle）
# 阴性对照：随机路径应 404；user/1%27 应返回 {"code":-1,"msg":"invalid param"}（Long 强类型）