# SevenAI 主站灰云源站 37.123.193.176:80 明文直出业务 API（sk- key 明文链路可截获）

## 前置条件
- 能访问 37.123.193.176:80（主站灰云源站明文端口，未挂 Cloudflare、无 HSTS）
- 任意 sk- API key（用于演示明文截获面；无 key 也能验证 API 层可达，返回 401 API_KEY_REQUIRED）
- 出口建议走 mitmproxy + `--noproxy '*'` 直连源站（注意：走本地 HTTP(S) 代理时 `--resolve` 被忽略，实际打到代理而非源站，见 kb 条目 curl-resolve-ignored-behind-http-proxy）

## 验证步骤（curl --resolve 直连源站 80）
1) SPA 明文直出：
   curl --noproxy '*' -sS -D - http://test.sevenai.moe/ --resolve test.sevenai.moe:80:37.123.193.176
   → HTTP/1.1 200 OK / Server: nginx/1.22.1 / Via: 1.1 Caddy / Content-Type: text/html; charset=utf-8 / len=5864 / title=SevenAI - AI API Gateway
   判据：200 + 完整 SPA，且无 Location/301/308、无 Strict-Transport-Security → 明文直出成立。

2) 业务 API 明文可达：
   curl --noproxy '*' -sS http://test.sevenai.moe/api/v1/settings/public --resolve test.sevenai.moe:80:37.123.193.176
   → 200 len=5074 {"code":0,"message":"success","data":{"registration_enabled":true,...}}
   判据：与 443 同响应逐字一致 → 业务面未强制 HTTPS。

3) OpenAI 兼容 /v1 端点明文可达（sk- key 明文传输面）：
   curl --noproxy '*' -sS -X POST http://test.sevenai.moe/v1/chat/completions \
     -H 'Host: test.sevenai.moe' -H 'Content-Type: application/json' \
     --resolve test.sevenai.moe:80:37.123.193.176 \
     -d '{"model":"gpt-4o-mini","messages":[{"role":"user","content":"hi"}]}'
   → 401 len=143 {"code":"API_KEY_REQUIRED","message":"API key is required in Authorization header (Bearer scheme)..."}
   判据：真实 OpenAI 兼容 API 层在明文链路可达；带有效 key（Authorization: Bearer sk-<key>）时请求进入真实应用层 → 用户明文携带 sk- key 可被中间人截获。

## Host 矩阵对照（判定哪些 Host 明文直出）
- Host: test.sevenai.moe / sevenai.moe → 200 完整业务面（SPA + settings + chat 401），行为一致
- Host: fast.sevenai.moe → 308 Location: https://fast.sevenai.moe/（该子域强制 HTTPS，不适用）
- 无 Host → 200 631B 「连接测试」静态页（非业务）
- Host: nosuch.invalid → 502 len=0

## 失败时的常见原因
- 走了本地 HTTP(S) 代理：`--resolve` 被忽略、实际打到代理而非源站 → 必须 `--noproxy '*'` 并用 `-w '%{remote_ip}'` 复核对端为 37.123.193.176。
- 目标已强制 HTTPS：若返回 301/308 或带 Strict-Transport-Security，说明该 Host 已上 HTTPS，本条不适用（对照 fast 子域）。
- 源站已挂 CDN/封禁出口：换 mitmproxy 出口 IP 重试。

## 结论
37.123.193.176:80 对业务 Host（test/sevenai）明文直出主站完整业务面（SPA + /api/v1/* + /v1/*），用户在明文链路携带 Authorization: Bearer sk- 调 /v1/chat/completions 时 key 可被中间人截获，属配置缺陷·明文HTTP传输（未强制 HTTPS、缺 HSTS）。