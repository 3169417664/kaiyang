## 判据
- `GET /player/session/authconfig?userType=player` 无需认证返回 firebaseConfig（enabledProviders 含 email）→ 该项目可客户端 signUp。
- 后端 register/session/open 接受 Firebase idToken，不校验 email_verified → 免验证邮箱开户。
- 低权限玩家会话可读 /player/disbursement/config、/player/payment/config → 支付凭据下发给前端。

## 命令链（全部实测 200/201）
```
# 1. 取 player Firebase 配置（必须带浏览器 UA + Site-Domain，curl 默认 UA 被 ALB 403；vhost 无 DNS，须 Host 头 + --resolve）
curl -sk --resolve play.peakplay.com:443:44.206.54.23 -H 'Host: api.peakplay.com' \
  -H 'Site-Domain: play.peakplay.com' -H 'User-Agent: Mozilla/5.0 ...' \
  'https://play.peakplay.com/player/session/authconfig?userType=player'
# → {"firebaseConfig":{"apiKey":"AIzaSyDznd…","projectId":"scion-firebase-prod-players",…}}

# 2. Firebase 自助注册（无需验证邮箱，email_verified=false 也能走完全程）
curl -sk -X POST "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=<apiKey>" \
  -H 'Content-Type: application/json' \
  -d '{"email":"qa.expl.<epoch>@gmail.com","password":"<强口令>","returnSecureToken":true}'
# → 200 idToken

# 3. 注册玩家（attribution.raw.url 必填，缺失 500 REGISTER_FAILED）
curl -sk --resolve play.peakplay.com:443:44.206.54.23 -X POST \
  -H 'Host: api.peakplay.com' -H 'Site-Domain: play.peakplay.com' -H 'User-Agent: Mozilla/5.0 ...' \
  -H 'Content-Type: application/json' \
  -d '{"authKey":"<idToken>","name":"QA","attribution":{"raw":{"url":"https://play.peakplay.com/","referrer":"","userAgent":"<UA>"}}}' \
  'https://play.peakplay.com/player/account/register'
# → 201 {"accountCreated":true}

# 4. 开会话（HS256 sessionToken，TTL 5h + refreshToken）
curl … -d '{"authenticationMethod":"firebase","firebaseToken":"<idToken>","userType":"player","attribution":{"raw":{"url":"https://play.peakplay.com/"}}}' \
  'https://play.peakplay.com/player/session/open'

# 5. 取生产支付/出金配置
curl … -H "Authorization: Bearer <sessionToken>" 'https://play.peakplay.com/player/disbursement/config'
curl … -H "Authorization: Bearer <sessionToken>" 'https://play.peakplay.com/player/payment/config'

# 6. 续期：POST /player/session/refresh {"refreshToken":"<refreshToken>"} → 新 sessionToken（根 /session/refresh 是 operator 作用域，player 刷新必须走 /player/session/refresh）
```

## 坑 / 阴性情报
- api.peakplay.com 无 DNS，SNI=api 握手失败；必须 `--resolve play.peakplay.com:443:44.206.54.23` + `Host: api.peakplay.com`。
- curl 默认 UA 被 ALB 403，必须带浏览器 UA；Site-Domain 头也要带。
- operator 项目（scion-firebase-prod-operators）signUp → 400 ADMIN_ONLY_OPERATION，同手法打不进 operator 面。
- 玩家 token 访问 /player-ops/*、/iam-ops/* → 403。
- 真实出金有门：POST /player/redemptions/intent → 401 challenge type=geolocation（Xpoint，clientKey=peakplay5937prod）。
- 禁止向 paysafe.com 发包验证 apiKey 有效性时，影响判定按"生产支付配置泄露 + 低权限可达"计。