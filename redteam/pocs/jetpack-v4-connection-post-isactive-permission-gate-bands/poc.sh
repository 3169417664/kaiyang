# 匿名
curl -s -o /dev/null -w '%{http_code}\n' -X POST https://bands.com/wp-json/jetpack/v4/connection \
  -H 'Content-Type: application/json' --data '{"isActive":false}'
# 期望 401 {"code":"invalid_user_permission_jetpack_disconnect","data":{"status":401}}

# 订阅者（应用口令 Basic Auth，等价 cookie+nonce 的 current_user）
curl -s -o /dev/null -w '%{http_code}\n' -u 'USER:APP_PASSWORD' -X POST https://bands.com/wp-json/jetpack/v4/connection \
  -H 'Content-Type: application/json' --data '{"isActive":false}'
# 期望 403 同 code，data.status=403

# 对照：isActive=true 两身份都 400 rest_invalid_param
# 负控：POST /wp-json/jetpack/v4/zz-no-such → 404 rest_no_route
# GET /wp-json/jetpack/v4/connection/plugins → 匿名 401 invalid_user_permission_activate_plugins
# 只有出现 200 + 连接状态/token 回显才按 unauthorized/info-expose 上报
