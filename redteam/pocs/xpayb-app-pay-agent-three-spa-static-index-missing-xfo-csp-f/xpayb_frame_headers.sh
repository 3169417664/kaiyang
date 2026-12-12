#!/usr/bin/env bash
# 三套 SPA 静态 index.html 缺失 X-Frame-Options / CSP frame-ancestors 判定
# 用法: ./xpayb_frame_headers.sh [host ...]
# 注意: 有系统/记录代理时必须 --noproxy '*'，且用 GET 不用 HEAD

UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36}"
HOSTS=("$@")
[ ${#HOSTS[@]} -eq 0 ] && HOSTS=(app.xpayb.com pay.xpayb.com agent.xpayb.com)
PATHS=(/login /home /wallet /withdraw /address /pay-password)

for h in "${HOSTS[@]}"; do
  for p in "${PATHS[@]}"; do
    out=$(curl -sS --noproxy '*' -A "$UA" -m 10 -D - -o /dev/null "https://$h$p" 2>/dev/null)
    code=$(printf '%s' "$out" | head -1 | awk '{print $2}')
    ctype=$(printf '%s' "$out" | awk 'BEGIN{IGNORECASE=1}/^content-type:/{print $2}' | tr -d '\r')
    xfo=$(printf '%s' "$out" | awk 'BEGIN{IGNORECASE=1}/^x-frame-options:/{print $2}' | tr -d '\r')
    csp=$(printf '%s' "$out" | awk 'BEGIN{IGNORECASE=1}/^content-security-policy:/{print "PRESENT"}' | tr -d '\r')
    printf '%-20s %-14s code=%-4s ctype=%-10s XFO=%-10s CSP=%s\n' \
      "$h" "$p" "${code:-ERR}" "${ctype:-NA}" "${xfo:-NONE}" "${csp:-NONE}"
  done
done

echo
echo '--- 对照：应用层应发 XFO（证明静态层单独漏配）---'
curl -sS --noproxy '*' -m 10 -D - -o /dev/null -X POST "https://${HOSTS[0]}/api/v1/auth/login" \
  -H 'Origin: https://evil.example' -H 'Content-Type: application/json' \
  --data '{"mobile":"13800138000","password":"x"}' \
  | awk 'BEGIN{IGNORECASE=1} /^HTTP\//{print} /^x-frame-options:|^access-control-allow-origin:/{print}'

cat <<'EOF'

--- 判据 ---
18 条均为 200 text/html 且 XFO=NONE CSP=NONE  => 成立（全站静态层漏配）
任一返回 XFO=DENY/SAMEORIGIN 或 CSP 含 frame-ancestors 'self'/'none' => 该路径证伪
对照接口返回 400 且带 X-Frame-Options: SAMEORIGIN => 确认修复点在 nginx 静态 location

--- 下一步 ---
1) 真实浏览器 iframe 复核（frame.url / frame.title / 有无 Refused to display）
2) bundle grep top.location|frameElement|ancestorOrigins|self!==top 查 frame-busting
3) 收口可利用性：token 是否 sessionStorage、资金动作是否需支付密码二次确认
EOF