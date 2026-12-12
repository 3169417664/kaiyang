# 2026-11-19 实测（intent 25639）
# 0) 环境：临时邮箱 tempail.lol + 代理池出口（ipinfo PR AS6208 FiberX / MX AS13999 Mega Cable）
curl -X POST https://api.bunny.net/auth/register -H 'Content-Type: application/json' \
  -d '{"Email":"<temp>","Password":"<pw>","PowToken":"x"}'          # 204
# 邮箱确认后
curl -X POST https://api.bunny.net/auth/jwt -H 'Content-Type: application/json' \
  -d '{"Email":"<temp>","Password":"<pw>"}'                          # 200 {"Token": "..."}
JWT=<Token>; curl -H "Authorization: $JWT" https://api.bunny.net/user   # 注意：不要加 Bearer
# -> EmailVerified=true, CardVerified=false, TrialBalance=20.0, HasCompleteBillingProfile=false, DpaAccepted=false

# 1) 免卡建 pull zone
curl -X POST https://api.bunny.net/pullzone -H "Authorization: $JWT" -H 'Content-Type: application/json' \
  -d '{"Name":"t","OriginUrl":"https://example.com","Type":0}'       # 201, Id=<zone>
curl -sk -D- https://t.b-cdn.net/ | grep cdn-pullzone               # 200, cdn-pullzone: <zone>

# 2) addHostname（关键：根域归属校验）
curl -X POST https://api.bunny.net/pullzone/<zone>/addHostname -H "Authorization: $JWT" \
  -H 'Content-Type: application/json' -d '{"Hostname":"s3-beta-bn.xstaging.tv"}'
# 400 {"ErrorKey":"pullzone.domain_owned_by_another_account","Message":"The domain xstaging.tv cannot be registered because it is already in use on another account..."}
# static-ru/static-all.tradingview.com 同型（domain tradingview.com）
# 阳性对照：RDAP 404 的未注册域 -> 204 接受
curl -X POST ... -d '{"Hostname":"tv25639ctlzzq7k2m9.xyz"}'         # 204
# 变体：大写->同400；尾点->500；*.xstaging.tv->400 pullzone.hostname_validation_failed（要求 CNAME 到本 zone）；%2e->500
# DNS zone 同门禁：
curl -X POST https://api.bunny.net/dnszone -d '{"Domain":"xstaging.tv"}'   # 400 dnszone.domain_owned_by_another_account

# 3) 清理
curl -X DELETE https://api.bunny.net/pullzone/<zone>/removeHostname -H "Authorization: $JWT" \
  -H 'Content-Type: application/json' -d '{"Hostname":"tv25639ctlzzq7k2m9.xyz"}'   # 204
curl -X DELETE https://api.bunny.net/pullzone/<zone> -H "Authorization: $JWT"      # 204