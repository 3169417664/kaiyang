# openapi.zke.com 80 端口明文 HTTP 承载开放交易 API —— 复现脚本
# 目标：openapi.zke.com:80 -> 13.113.110.183 (AWS ALB) -> Envoy -> Spring Boot
# 零凭据，全部只读 GET

HOST=openapi.zke.com
IP=13.113.110.183          # 用 dig +short openapi.zke.com 复核后再用
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'

# 1) 明文口是否直接返回业务 JSON，且无 Location / 无 HSTS
curl -sS --noproxy '*' -A "$UA" -D - \
  --resolve "$HOST:80:$IP" \
  "http://$HOST/sapi/v2/time"
# 期望：HTTP/1.1 200 OK
#       Server: webserver
#       x-envoy-upstream-service-time: 12
#       Content-Type: application/json;charset=utf-8
#       {"serverTime":1794962708096,"timezone":"GMT+08:00"}
# 判据：无 Location，无 Strict-Transport-Security

# 2) 证明明文直达 Spring Boot 应用（非边缘静态页）
curl -sS --noproxy '*' -A "$UA" -D - \
  --resolve "$HOST:80:$IP" \
  "http://$HOST/actuator/health"
# 期望：200 {"status":"UP"}

# 3) 证明 API Key 头在明文通道被后端解析校验（只用假 key）
curl -sS --noproxy '*' -A "$UA" -D - \
  --resolve "$HOST:80:$IP" \
  -H 'X-CH-APIKEY: test' \
  "http://$HOST/sapi/v1/account"
# 期望：200 {"code":-2015,"data":null,"msg":"Invalid API key, IP or operation authority"}

# 4) 阴性对照：同后端的 appapi 入口在 80 端口正确强制 HTTPS
curl -sS --noproxy '*' -A "$UA" -D - -o /dev/null \
  "http://appapi.zke.com/sapi/v2/time"
# 期望：HTTP/1.1 301 Moved Permanently
#       Server: awselb/2.0
#       Location: https://appapi.zke.com:443/sapi/v2/time
# => 对照组有跳转，openapi 无跳转，定性为单入口 HTTPS 强制配置缺失