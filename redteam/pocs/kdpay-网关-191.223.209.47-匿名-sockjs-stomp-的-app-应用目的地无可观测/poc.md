# 复现（2026-11-19，零凭据，直连 191.223.209.47:80）
客户端：裸 WS 自建 SockJS/STOMP（i20216/stomp_raw.py 的 RawConn，Origin 任意，自选 uuid 作 Principal）
- CONNECT → CONNECTED version:1.2 user-name=<自选uuid>
- 正控：SUBSCRIBE+SEND /topic/zzz<marker> → 收到 MESSAGE（content-length 74）
- 负控：SEND /app/zzz<marker> → 静默
- 候选 15 条各 1 发 SEND（application/json，body 仅自建 marker），单帧间隔 ≥4s：
  /app/chat /app/chat/send /app/chatSocket /app/message /app/message/send /app/send
  /app/notice /app/order /app/reply /app/service/online /app/service/message /app/user
  /app/hello /app/greeting /app/echo
  结果：15/15 全部静默（无 MESSAGE、无 ERROR、无 close），连接仅有心跳 h，未触发 1002/429/403
- 落库回读：信封 POST /RjPipQorUP/service/message/tourists/history {uidFrom:"1",pageNum:1,pageSize:50} → 200 totalCount=533，marker 命中 0

# 结论
该挂载 /app/** 无可观测的 @MessageMapping 控制器；STOMP 应用目的地不构成 13405（绑定/SpEL/反序列化）或 13407（落库）的通路。
局限：void 且无副作用的 handler 在协议层不可观测，本结论为「有界矩阵无可达/可观测 handler」，非「Spring 未注册控制器」。

# 离线旁证
APK libapp.so strings 的 destination 只有 /user/topic/service/online、reply/、order-notice/、loginout；钱包 SPA 仅订阅 /user/topic/service/online，其聊天走裸 WebSocket /system/chatSocket/...（非 STOMP）。

# 复用建议
同一族（KDPay/CBPay/acemd 系）新网关先跑本矩阵（≤20 帧，3-4s/帧），全静默即收口，不必重派。