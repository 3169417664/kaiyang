# bitbase 推送域 WS 端点 query 参数挂起源站（CF 502）
# 目标：https://stream.bitbase.com
# 结论：/public 与 /private 带任意 query string → 源站不返回字节，CF 约 17–33s 后回 502
# 未认证；不带 query 时立即 400（基线）

UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 0) 基线：端点可用，立即 400
curl -sS -m 20 -A "$UA" -o /dev/null -w 'base /public -> %{http_code} t=%{time_total}\n' \
  'https://stream.bitbase.com/public'
# 期望：400  not a WebSocket handshake request: missing upgrade

# 1) 阳性：任意 query 即挂起，约 25s 后 CF 502
curl -sS -m 70 -A "$UA" -D hang_hdr.txt -o hang_body.txt \
  -w 'pos /public?x=1 -> %{http_code} t=%{time_total}\n' \
  'https://stream.bitbase.com/public?x=1'
# 期望：HTTP/2 502
#   server: cloudflare
#   cf-ray: <...>-GIG
#   content-length: 16
#   body: error code: 502

# 2) 同现象在 /private 上复现（非单路径偶发）
curl -sS -m 70 -A "$UA" -o /dev/null -w 'pos /private?x=1 -> %{http_code} t=%{time_total}\n' \
  'https://stream.bitbase.com/private?x=1'

# 3) 换参数名同样成立
curl -sS -m 70 -A "$UA" -o /dev/null -w 'pos /public?foo=bar -> %{http_code} t=%{time_total}\n' \
  'https://stream.bitbase.com/public?foo=bar'
curl -sS -m 70 -A "$UA" -o /dev/null -w 'pos /public?type=public -> %{http_code} t=%{time_total}\n' \
  'https://stream.bitbase.com/public?type=public'

# 4) 阴性对照：同主机同出口、带 query 的普通路径正常快速响应
curl -sS -m 20 -A "$UA" -o /dev/null -w 'neg /robots.txt?a=1 -> %{http_code} t=%{time_total}\n' \
  'https://stream.bitbase.com/robots.txt?a=1'
# 期望：404  t≈2.4s  → 排除代理/CF 对 query 的通用问题

# 实测记录（2026-11-18 22:05 UTC，经平台记录代理 127.0.0.1:21107）
#   /public              -> 400  (秒回)      not a WebSocket handshake request: missing upgrade
#   /public?x=1          -> 502  t=24.67s    cf-ray a5ca45da0a0f64d5-GIG
#   /private?x=1         -> 502  t=17.5s
#   /public?foo=bar      -> 502  t=32.4s
#   /robots.txt?a=1      -> 404  t=2.36s