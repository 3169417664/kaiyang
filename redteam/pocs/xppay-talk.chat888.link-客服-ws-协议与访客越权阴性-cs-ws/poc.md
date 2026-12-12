## 协议
1. 建会话：GET /cs-api/v1/visitor/challenge（5 字符图片码，ddddocr 可识别）→ POST /cs-api/v1/visitor/session（body: ticket/deviceId/source/orderNo/pageFrom/intent/challengeId/challengeAnswer/challengeToken）→ 返回 sessionId/visitorToken/wsToken。
2. 取 WS 票据：POST /cs-api/v1/visitor/ws，**头必须是 X-Cs-Visitor-Token: <visitorToken>**（不是 Authorization: Bearer，用 Bearer 会 401「请重新进入会话」），body {"sessionId":<sid>} → {"wsToken":"<32 字符 base64url，一次性>"}。
3. 连 wss://<host>/cs-ws（无 query、无 subprotocol），首帧 {"type":"auth","token":<wsToken>} → 服务端 {"type":"ready"}；之后每 30s {"type":"ping"}。
4. 发消息仅 {"type":"message","clientMsgId":"<uuid>","body":"<text>"}；服务端回推 {"type":"message","id","sessionId","sender":"VISITOR",...}。HTTP POST /cs-api/v1/sessions/{id}/messages 是 405，访客消息只走 WS。
5. 收帧：message / message.revise / read / session / error。

## 关键坑
Python websocket-client 直连（任意 Origin/UA）→ 101 后立即 close code 1008（trace: b'\x88\x02\x03\xf0'），在 auth 之前，属 TLS/头部指纹拦截；必须用 Playwright/真实浏览器页面上下文 new WebSocket。

## 阴性结论（已实测）
- sender 伪造（WELCOME/AGENT/agentId）→ 服务端强制写回 VISITOR。
- 帧内 sessionId/room、URL ?sessionId= 覆盖 → 全部忽略，只落自己绑定的会话。
- subscribe/join/watch → 无响应、无跨会话事件；两会话互不接收对方消息。
- message.revise/recall/session 控制帧 → 无效/无响应。
- HTTP 用 A 的 X-Cs-Visitor-Token 打 B 会话：GET messages、POST read/faq/close/images 全部 403「该会话未通过当前身份验证」。
- wsToken 一次性，重放 → error「连接凭证无效或已过期」+ close 1008。

## 复用口径
换成其他部署时先按上面协议建 2 个自建会话做 A/B 对照：A 发消息帧带 sender 与他会话 id，看回推的 sender/sessionId 是否被服务端覆盖；再测 HTTP 侧跨对象。全部被覆盖/403 即阴性，不要因 Python 客户端 1008 误判 WS 不可用。