## 取 JWT
匿名 POST https://888.dsyule58.com/APIV2/GraphQL?l=zh-cn&pf=web
{"query":"{CustomerService(input:{user_account:\"ACCOUNT\"}){little_bear_link}}"}
→ GET little_bear_link → HTML 中 window.config = JSON.parse(base64DecodeUnicode('...')) → cfg.jwt 即 24h HS256 JWT（claims: clientId=ACCOUNT_<unixts>, originalClientId=ACCOUNT, userProfile 桩 isLogin=false）。
登录 GET 同时下发 INGRESSCOOKIE（Netscape cookie 第7列），socket 握手要带。

## socket（WSS，可用）
url = wss://kf.wisdomccs.com/socket.io/?EIO=4&transport=websocket&token=<JWT>
headers: Origin: https://kf.wisdomccs.com, Cookie: INGRESSCOOKIE=...
握手: 收 0{"sid":...} → send "40" → 必须继续 drain 直到收到【两个】"40"（重复 ack）；只收一个就发命令会把第二个 40 当成命令响应而误判「无响应」。
收 "2" 要回 "3"。

## 只读命令（客户端角色可用）
1) 发 42["conversation.command.get",{"messageId":"conversation.command.get"}]
   无会话: 42["conversation.command.get.error",{"data":{"error":{"type":"SocketNotFoundError","code":"888.014.404","message":"The conversation does not exist."}}}]
   有会话: conversation.ack.got（未复现正例）
2) 发 42["conversation-replies.command.get",{"messageId":"conversation-replies.command.get","limit":20,"order":"desc","sort":"createdAt"}]
   payload 不含 conversationId，服务端按 JWT 作用域取数。
   pointer 必须是省略或 null；pointer:0 或 "0" 会回 888.014.422 "Incorrect input format fields:[pointer]"。
   无数据: 42["conversation-replies.ack.got",{"data":{"hasNext":false,"conversationReplies":[]}}]

## 坑
- EIO=4 polling：OPEN 返回 "97:0{...}"，但 POST "40" 后的 GET 恒 {"code":1,"message":"Session ID unknown"}（ingress/节点粘性），不可用；改 WSS。
- 短时间多次 WSS 建连会被边缘以 SSL EOF 掐断，冷却 30-60s 恢复。
- 客户端角色对 conversation.assistant.command.active / conversation.command.select 静默丢弃（无 ack）。

## 实战结论（同一目标）
3 个真实账号 + 1 个自建对照全部 404/空数组，未读到任何会话；匿名 SSO 的 clientId 带时间戳，与平台登录态的 clientId=ACCOUNT（无时间戳、profile 回填真实 PII）不同 —— 若会话按 clientId 绑定，匿名 SSO 读不到历史。