#!/usr/bin/env bash
# Seagm App API：/app/auth/dev_login 生产环境未认证签发 guest userToken
# 用法：bash seagm_dev_login_guest_token.sh [host]   （默认 api.seagm.com）
# 环境：需能直连目标（本机有代理时务必 --noproxy '*'，否则会撞 CF 403 / 拿到改写后的假回包）
set -u

H="${1:-api.seagm.com}"
UUID="${UUID:-37021372-879e-4bc9-b210-edd0f9c1398c}"   # 任意随机 UUID，与 token 内 d 绑定
CURL=(curl -sS --noproxy '*' -A 'okhttp/4.12.0' --max-time 20)

DEV_HEADERS=(
  -H 'api-version: 3'
  -H "DeviceUUID: ${UUID}"
  -H 'ChannelId: googleplay'
  -H 'Resolution: 1080x2340'
  -H 'DevName: sdk_gphone_x86'
  -H 'DevType: android'
  -H 'SysVersion: 13'
  -H 'SysLocale: en-MY'
  -H 'SysCountry: MY'
  -H 'PackageName: com.seagm.store'
  -H 'VersionCode: 3742'
  -H 'Version: 3.7.42'
  -H 'Accept: application/json'
)

echo '=== [1] baseline: /app/system/config without token (expect code 10000 Invalid User Token) ==='
"${CURL[@]}" -X POST "https://${H}/app/system/config" "${DEV_HEADERS[@]}" -d '' ; echo

echo '=== [2] dev_login: anonymous token issue (expect code 200 + userToken/sessionId) ==='
RESP=$("${CURL[@]}" -X POST "https://${H}/app/auth/dev_login" "${DEV_HEADERS[@]}" \
  -H 'Content-Type: application/x-www-form-urlencoded' -d '')
echo "$RESP"

UT=$(printf '%s' "$RESP" | grep -oE '"userToken":"[^"]+' | cut -d'"' -f4)
AT=$(printf '%s' "$RESP" | grep -oE '"sessionId":"[^"]+' | cut -d'"' -f4)
[ -z "$UT" ] && { echo '[!] no userToken -> 版本号/设备头不对或 dev 路由已下线'; exit 1; }

echo '=== [3] token payload decode (u=10000 guest, d=DeviceUUID) ==='
P=$(printf '%s' "$UT" | cut -c5- | cut -d. -f1)
printf '%s' "$P" | tr '_-' '/+' | awk '{l=length($0)%4; if(l==2)$0=$0"=="; else if(l==3)$0=$0"="; print}' | base64 -d 2>/dev/null; echo

echo '=== [4] protected endpoint WITH token (expect code 200) ==='
"${CURL[@]}" -X POST "https://${H}/app/system/config" "${DEV_HEADERS[@]}" \
  -H "user-token: ${UT}" -H "appToken: ${AT}" -d '' ; echo

echo '=== [5] negative control: /app/user/user_info (expect 401 Please login) ==='
"${CURL[@]}" -X POST "https://${H}/app/user/user_info" "${DEV_HEADERS[@]}" \
  -H "user-token: ${UT}" -H "appToken: ${AT}" -d '' ; echo

echo '=== done. 约 120 次请求后会触发 401114 Your request is limited (按出口 IP)，请串行且间隔 >=1s ==='