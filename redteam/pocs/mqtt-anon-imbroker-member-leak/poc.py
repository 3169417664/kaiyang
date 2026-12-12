## 场景
体育/博彩类 SPA 的前端聊天室走 MQTT over WSS（mqtt.js），后端提供 anonymous 匿名访客凭据接口。凭据接口往往覆盖在 WAF 单路径白名单之外或可反斜杠绕过，且凭据明文下发。

## 判据
1. 前端 JS 搜 `establishMqtt` / `mqtt` / `connect(url+"/mqtt"` —— 能直接读到连接参数：
   `connect(addr+"/mqtt", {username, password, clientId: <JWT>, keepalive:40})`
   **关键：clientId 是 HS256 JWT（不是 username）**，用 username 当 clientId 服务端会静默断开。
2. 找房间号：anonymous 的 `chatRoomDetail` / `chatRoomConnector` 传 `{matchId, venueName, anchorRoomId}`（注意：传 `chatRoomNo` 会返回"该聊天室未创建"）。matchId 从 `popularLive/v1/getPlayingVideo` 之类的未授权接口取。
3. `chatRoomConnector` 会返回真实 `imTopic`（如 `topic/topic_100_r_<imId>`）与 `imId`。

## 请求链（完整）
```
POST /api\game\chatroom\anonymous\v1/baseParameters   {}          -> username/password/clientId(JWT)/address
POST /api\game\live\popularLive\v1/getPlayingVideo    {}          -> matchId/venue
POST /api\game\chatroom\anonymous\v1\chatRoomConnector {matchId,venueName,anchorRoomId:""} -> imId/imTopic
```
签名头（KK 网关）：
```
TB-CLIENT-TYPE: web_s1
TB-CLIENT-ORIGTYPE: web
TB-VERSION: v1.0.1
TB-SITE-ID: <4 等>
TB-TOKEN: (空)
X-KK-APPKEY: <前端解出>
X-KK-SVN: 3
X-KK-NONCE: <16 rand>
X-KK-TIMESTAMP: <ms>
X-KK-SIGN: sha1({}|nonce|ts|secret)
curl 必须 --path-as-is 保留反斜杠
```

## 利用（读）— 手工 MQTT 3.1.1 codec 要点
用 websocket-client 手工编 MQTT 包（或装 mqtt.js）：
- `GET wss://<im>/mqtt`，`Sec-WebSocket-Protocol: mqtt`，忽略自签证书 → 101
- CONNECT: proto "MQTT", level=4, flags=0xC2, keepalive=60, payload=[clientId(JWT), username, password] → CONNACK `20 02 00 00`
- SUBSCRIBE 精确 topic（packet_id=1, qos=0）→ SUBACK `90 03 00 01 00`
- 房间 topic 是**全平台会员活动汇聚通道**：持续收到 `msgType:8`（进入聊天室）事件，含 `username/userId/level/userAvatar/siteName/venueName` 与雪花事件 id，跨多品牌站点。实测 240s 25+ 条、20+ 唯一会员。

## 坑 / 边界
- 只用精确 topic 订阅；订阅 `topic/#`、`#`、`private:*` 会被 broker 直接断连（白名单制）。
- 向房间 topic publish **不会广播**（无回环、监听端收不到），只读不可写，别指望伪造公屏发言。
- anonymous 凭据 JWT 不能用会员 secret 重签，也不能当 TB-TOKEN 打通会员接口（10113 Illegal requests）。
- 备用 wss 域名列表多为死域名（连接拒绝/无 DNS），只主域可用。

## 产物（源会话 conv-497）
mqtt2.py（MQTT codec）、mqtt_room_listen.py（订阅并落 jsonl）、mqtt_grab.py（串联取凭据→取房间→监听）、room_all.jsonl。

## 产出价值
会员画像（用户名/UID/VIP/头像/所属站点/场馆），可用于精确社工、钓鱼定向、账号撞库目标池。