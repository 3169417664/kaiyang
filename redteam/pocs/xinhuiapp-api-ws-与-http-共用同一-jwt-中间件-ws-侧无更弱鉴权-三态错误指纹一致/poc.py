目标: https://www.xinhuiapp.com/api/ws 与 https://api.xinhuiapp.com:8080/api/ws（Gin + nginx1.26.3，CloudFront 前置）
前端真值: `new WebSocket(`${baseUrl}/api/ws?token=${token}`)`，token 取自 localStorage["token"]（与 HTTP 同一 JWT），无额外参数。

结果（原生 TLS1.2 socket，Upgrade: websocket + Sec-WebSocket-Version: 13 + 随机 Sec-WebSocket-Key）:
- 无 token            -> 401 / 33B {"error":"未提供认证信息"}
- token=随机串        -> 401 / 33B {"error":"无效的认证信息"}
- alg=none 空签名 JWT -> 401 / 33B {"error":"无效的认证信息"}
- HS256 截断签名 JWT  -> 401 / 33B {"error":"无效的认证信息"}
- 对照 /api/zz-not-exist-7f3a -> 404 / 18B "404 page not found"
全程无 101、无 Sec-WebSocket-Accept、无首帧。

结论: WS 与 HTTP 共用同一 JWT 中间件（错误文案逐字一致，含 401 前置于路由匹配之外的登录校验），WS 侧不存在独立弱鉴权。
注意事项: 本机 curl/websockets 默认走 http(s)_proxy 会让 WS 升级挂起（"200 Connection Established" 后 SSL eof/超时），需 unset 代理或用裸 socket。
后续: 一旦取得任何有效 JWT，用真实 token 重连 /api/ws 抓首帧，判断推送是否含用户/订单/资金数据（客户端有 type=force_logout 等消息分支）。