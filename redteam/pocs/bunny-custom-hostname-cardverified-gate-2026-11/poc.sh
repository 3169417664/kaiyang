# 2026-11-19 实测（本机 Linux，--noproxy '*' 直连）
# 1. 边缘复核
dig +noall +answer static-ru.tradingview.com CNAME   # -> tradingview-static.b-cdn.net
curl -sk -D- https://static-ru.tradingview.com/ | head  # HTTP/2 403, server BunnyCDN-UK1-1312, 714B, 无 cdn-pullzone
curl -sk https://zzq<rand>.b-cdn.net/ | wc -c          # 714 同型 → 通用未配置页
# 2. Host 路由证明（同一边缘 IP）
curl -sk --resolve static.tradingview.com:443:79.127.237.132 -D- https://static.tradingview.com/
# -> 403/2334B, cdn-pullzone: 1847474, cert CN=*.tradingview.com
# 3. 免卡账号门禁
POST https://api.bunny.net/auth/register {"Email":..,"Password":..,"PowToken":"x"}   # 204
POST https://api.bunny.net/auth/jwt                                                 # 200 Token
GET  https://api.bunny.net/user       # EmailVerified=false, CardVerified=false, TrialBalance=20
# 邮箱确认后 + POST /user 补资料 + POST /user/dpa/accept
POST https://api.bunny.net/pullzone   # 400 {"ErrorKey":"user.insufficient_balance","Message":"Your account is not currently allowed to add new zones"}
POST https://api.bunny.net/loadbalancer  # 200 (可建)，但 /loadbalancer/{id}/addHostname -> 404