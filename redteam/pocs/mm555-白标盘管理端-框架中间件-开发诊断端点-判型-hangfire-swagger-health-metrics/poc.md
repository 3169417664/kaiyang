## 已证否（20434656-xy8 @216.250.97.6，2026-11-16 16:2xZ）
nginx 原生 404 / Content-Length: 0（= 该 vhost 不存在该路径）：
- /hangfire
- /openapi.json
- /health
- /mini-profiler-resources/includes.js
- /System/Install

未定音（出口 geo 403 11607~11610B 或 000 抖动，不当结论）：
/hangfire/stats /hangfire/queues /hangfire/jobs/enqueued /swagger /swagger/v1/swagger.json
/healthz /metrics /quartz /quartz-ui /elmah.axd /serilog /api/health /Setup /Setup/Index
/Install /System/Setup /GameRule/Index /Home/ServerTime /Notices/Msg

## 判据（可复用）
1. 本族「路径不存在」= `HTTP/1.1 404` + `Server: nginx/1.18.0 (Ubuntu)` + `Content-Length: 0` + 空体，
   与随机路径（如 /zzqnosuch_<rand>）逐字节同形。
2. 403 + 11607~11610B 自绘页（正文「访问地区受限」+ Country + 域名族 JS 数组）=
   出口 IP 被源站 geo 中间件拒，与请求路径无关 —— 同一路径换出口可 403↔404，绝不能当路径存在证据。
3. 必须每出口先做阳性对照 GET / = 200/8364 或 7747（管理员登录）/ 7024（用户登录），
   否则 404 也可能是落到了非承载 vhost。
4. keep-alive 会造成假 000，每发加 `-H 'Connection: close'`（#3706 结论）。

## 出口池劣化观测（2026-11-16 16:20~16:45Z）
#3647 的 alive_exits.json 大面积失效：
124.105.55.176:30906 → SOCKS ack 失败/403 geo；202.178.114.61:4145 → 403/11609；
36.37.244.41:5678 → 403/11607；103.182.22.187:9000 → 403/11609；119.93.82.236:1080 → 403/11608；
159.192.121.240:4145、1.179.172.45:31225、1.20.254.32:4153、49.229.36.171:4153 → 000 超时。
唯一「非 geo」出口 14.241.242.177:1080 回真实 nginx 头但 >50% 请求 18s 超时。
对照：同一批出口在 14:2xZ（#3681）时 1.179.172.45:31225 还能回 200/7747 → 2 小时内劣化。