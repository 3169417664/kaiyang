# duelbits 匿名 ticket → 全局注单流

## 前置
- 无需账号；直连（requests trust_env=False / curl --noproxy '*'），Origin: https://duelbits.com
- 浏览器 UA + sec-ch-ua

## Step 1 领票
GET https://duelbits.com/auth/token
-> 200 {"token":"<JWT>"}     # 无 Cookie、无 Authorization
JWT 解码（RS256, sig 342B）：
 header  {"alg":"RS256","typ":"JWT"}
 payload {"id":"<opaque>","iat":<ts>,"exp":<ts+30>,"aud":"https://duelbits.com",
          "iss":"Duelbits","sub":"ticket:websocket"}
=> 30s 有效、一次性、不绑定用户

## Step 2 Engine.IO 握手 + 命名空间连接
GET  https://duelbits.com/ws/socket.io/?EIO=4&transport=polling
  -> 0{"sid":"Mxuv84HhOtxK3Xu2ADKV","upgrades":[],"pingInterval":25000,"pingTimeout":5000,"maxPayload":10000}
POST 同 URL &sid=<sid>   Content-Type: text/plain;charset=UTF-8
  body: 40{"token":"<JWT>"}
  -> 40{"sid":"W38K_JaKdaEWr4FuADKW"}   # 接受
GET  同 URL &sid=<sid>   （轮询取事件）

## Step 3 实测事件（未登录会话，2s 内）
42["time",1794518846936]
42["blocked",{"reason":"region_page","location":"us"}]
42["bet",{"id":"3ad5ae39-...","timestamp":1794518844262.8271,
          "game":"nolimit:SoakedBySeamen","title":"Soaked By Seamen","bet":500,"win":460,
          "user":{"id":"6659917a-7a77-4294-a319-8e715b991006","displayName":"zaju1123321",
                  "registered":1726940994394,"authRole":0,"level":7,"verified":false,"progress":0.11256},
          "large":false,"lucky":false}]
42["win",{"id":"5a5b4dd7-...","game":"pragmaticexternal:...","bet":56,"win":1596,"user":null,"large":false,"lucky":true}]
=> 匿名持续观测他人 UUID/昵称/注册时间/等级/认证状态/游戏与下注派彩金额

## 票据行为对照（都做过）
- 一次性：同 ticket 第 2 次 -> 44{"message":"Could not establish connection"}
- 3 并发同一 ticket -> 仅 1 成功
- 未使用但过期（等 31s, exp-iat=30）-> 44
- 伪造 alg=none 原 payload / 改 aud=dev、ws / 改 id=admin&sub=user:1 / 换签名 payload -> 一律 44 或 400 Session ID unknown
- 错误端点：/gs/socket.io/ 握手 200 后 400 {"code":1,"message":"Session ID unknown"}；
  ws.duelbits.com/socket.io/ -> 404 general.NotFound；duelbits.com/socket.io/ -> SPA HTML
- auth:authenticate {access:...} -> 431/432/433 Invalid access token（另有账号态通道，与本条无关）

## 判据 / 失败原因
- 成立：匿名取票 + 40{"sid"} 接受 + 42 帧含他人 user.id/displayName
- 收到 44 就重新取票（30s/一次性），不要复用
- 只有 time/blocked 帧多为地区档位（region_page），换出口 IP/语言头
- 必须直连，mitm 代理常 TLS EOF
- 与 kb#28824 区分：那条是 /ws/user/{uuid}/profile + /user/bets/live 显式 IDOR；
  本条是无标识的全局广播流 → 持续监控全站注单