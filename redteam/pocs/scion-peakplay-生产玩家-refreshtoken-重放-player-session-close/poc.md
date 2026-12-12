# 结论（negative）
- `POST /player/session/refresh`：同一 refreshToken 可反复换发 sessionToken；每次返回的 refreshToken 会重新签发（字节不同），但历史 token 全部继续有效；sessionId 不变；refreshToken TTL=1 天，滑动续期。
- `POST /player/session/close`（body 必须含 sessionToken）：200 空体，但之后 sessionToken 仍可访问 /player/account、refreshToken 仍可续签 → 登出不吊销任何东西。
- `POST /player/session/open {userType:"operator"}`：200 另发 sessionId，claims 无角色/权限，/player-ops/* 仍 403 → 不提权。
- 跨 Site-Domain：仅 play.peakplay.com / peakplay.com 通过（siteId 不变），其它域 400 Malformed。
- 无法跨玩家：内层 sessionToken 独立强验签（finding 21976/KB 1191），无接口返回他人 refreshToken；resync 仅删孤儿账号（finding 11984）。故维持 low，别再尝试升级为跨用户接管。

# 本目标网络/客户端选型（实测）
- curl(LibreSSL 3.3.6) 经 HTTP CONNECT 代理打 api.production.rubyscion.tech 报 `error:1404B42E tlsv1 alert protocol version`；同一代理用 Python requests(OpenSSL) 正常 200。
- 直连/recorder(127.0.0.1:8788)/代理池 GW-01-HK 出口 → 目标 ALB 统一 403（520B awselb 页）；可用外部住宅出口：122.246.4.30:17981（HTTP CONNECT）。
- identitytoolkit.googleapis.com 走该住宅代理会 SSL EOF，需直连（trust_env=False 且 proxies=None）。

# 修复建议
refreshToken 轮换+重用检测（token family），服务端 session store，close/logout 吊销 sessionId 与 family，userType 服务端授权校验。
