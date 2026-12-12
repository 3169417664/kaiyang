B=https://officialadmin.adcs02.top
# 六类旁路端点全部 404/49B code:6003，与随机路径同构
for p in /api/admin-api/auth/v1/user/register /api/admin-api/auth/v2/user/register \
         /api/admin-api/auth/v1/user/refresh-token /api/admin-api/auth/v1/user/reset-password \
         /api/admin-api/auth/v1/sms/send-code /api/admin-api/auth/v1/social/login \
         /api/admin-api/auth/v1/zzrand9345; do
  echo -n "$p -> "; curl -sk -m 8 -A "$ARTEX_UA" -H 'Content-Type: application/json' -X POST -d '{}' \
    -w ' http=%{http_code} size=%{size_download}\n' "$B$p"
done
# sso 面实测
curl -sk -A "$ARTEX_UA" "$B/api/admin-api/auth/sso/metrics"     # 200 code:0 指标
curl -sk -A "$ARTEX_UA" "$B/api/admin-api/auth/sso/validate?ticket=zzrand"  # loggedIn:false
curl -sk -A "$ARTEX_UA" "$B/api/admin-api/auth/sso/userinfo?sessionId=zzrand" # code:11
# 登录面 recaptcha 魔法值 123456 可落到账号层（code:26/27）
curl -sk -A "$ARTEX_UA" -H 'Content-Type: application/json' -X POST \
  -d '{"loginEmail":"kefu@devadcs01.top","password":"wrong","recaptchaToken":"123456"}' \
  "$B/api/admin-api/auth/v1/user/login"   # -> code:27