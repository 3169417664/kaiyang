## 漏洞定性
Centrifugo 通知服务把「共享通知频道」的 presence（在线状态/上下线事件）面向任意订阅者广播，payload 里带其它在线用户的 token.sub 标识（形如 biggerz_<uid>，即平台用户 ID）。任意注册用户用自己账号换一张合法 subscription token，订阅共享频道 wsh:biggerz:payments_events / payments_changes / payment_account，即可实时枚举平台所有在线用户 ID 及上下线事件。资金事件本体不跨用户投递（复测 0 publication），故仅构成低危信息暴露。

## 前置条件
1. 任一注册账号（一次性测试账号即可），拿到 _casino_session。
2. 经 GET /api/notification_center/centrifugo/subscription 用该会话换成绑定 sub 的 subscription token（RS512 JWT，长有效期）。
3. WebSocket 客户端（能处理 Centrifugo 裸 JSON，连接后发 {} 作 ping/pong）。

## 复现步骤
1) 用 B 账号会话换 token：
   curl -H "Cookie: _casino_session=$SESS_B" \
     https://api.biggerz.com/api/notification_center/centrifugo/subscription
   → {"user":"biggerz_136822","token":"<RS512 JWT>"}
2) 连 WS：wss://api.biggerz.com/ws/notifications/tertiary/connection/websocket，携带 token，
   随后 {"subscribe":{"channel":"wsh:biggerz:payments_events"}} 等三条共享频道（无 #user 后缀）
   → {"id":2,"subscribe":{"recoverable":true,"epoch":"...","positioned":true}} 三条全部成功
3) 第二账号 A 同样连接并订阅同一批频道，观察互见：
   B 连接收到 PUSH {"push":{"channel":"wsh:biggerz:payments_events","join":{"info":{"user":"biggerz_136927","client":"..."}}}}
   A 连接对称收到 biggerz_136822 的 join。

## 判据
- presence 跨用户可见：订阅者实时收到其它在线用户的 token.sub（biggerz_<uid>）及 join/leave。
- 负对照：订阅他人私有频道 wsh:biggerz:payments_events#biggerz_<other> → {"id":9,"error":{"code":103,"message":"permission denied"}}（频道鉴权本身按 token.sub 生效，泄露仅限共享频道 presence 层）。
- 资金事件侧：共享频道不投递任何跨用户 publication（窗内含建单与 pending→canceled 自动过期，publication 计数仍为 0）。

## 失败常见原因
- 拿到 401/无 token：subscription 端点需带有效 _casino_session。
- 订阅被 103 permission denied：把频道名写成了带 #user 后缀的私有频道；共享频道不带后缀。
- WS 无输出：Centrifugo 需正确处理裸 JSON 心跳（发 {} 收 {}）。
- 未复现 join：需至少两个用户连接同一共享频道，离开/加入才产生 join/leave。

## 影响边界
泄露面=在线状态与用户 ID 标识；不构成资金通道。web 平台流量快照按 HTTP 粒度采集，WS 长连接帧无对应 traffic_id，证据以落盘日志为准。