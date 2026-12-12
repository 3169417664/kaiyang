# Aivora agent 内部 RPC 换载体判层（阴性：CW 路径规则）

## 实测矩阵（16 发，6 个 socks 出口，逐发≥3.6s）

| # | 载体 / 路径 | 结果 |
|---|---|---|
| R1 | api 直连 GET /spot/api/sapi/v1/head（锚定） | 200 / 66B / sha16=25cbc230cdee8bea |
| R2 | api 直连 GET /customer/api/common/getUserInfo + 自控 D 票 | 200 / 127B / 48db2ae90998a2d9 / code0 uid=10041188 |
| R3 | api 直连 POST /spot/api/agent/rpc/feature_chat 空体 | 403 / 0B / e3b0c442 |
| R4 | api 直连 POST /spot/api/agent/rpc/insert_conversation_message 空体 | 403 / 0B / e3b0c442 |
| R7 | ws+XFH 正控 POST /customer/api/user/user_center_info {} | 200 / 78B / d91a2d379079ea48 / code10002 |
| R8/R9/R11 | ws+XFH 同上两 rpc 路径 空体 | 403 / 0B / e3b0c442 |
| V1 | ws POST /spot/api/agent/rpc;x/feature_chat | 403 / 0B |
| V2 | ws POST /spot/api/agent/r%70c/feature_chat | 429 / 89B / {"event_id":"31-clou-133-...","error_msg":"Access denied."} |
| V3 | ws POST /spot/api/agent/rpc//feature_chat | 403 / 0B |
| V4 | ws POST /spot/api/agent/rpc/feature_chat/ | 403 / 0B |
| V5 | ws POST /spot/api/agent%2Frpc/feature_chat | 403 / 0B |

必带 ws 载体头：`Host: ws.aivora.com` + `X-Forwarded-Host: api.aivora.com` + `platform: ANDROID` + `exchange-client: app` + `x-app-version: 5.6.5`。

## 判读
- 403 全为空体（sha16=e3b0c442），无 Spring 信封、无业务 code ⇒ CW 边缘规则，请求未进应用层。
- 同刻 ws 正控 200/78B code10002 ⇒ 载体本身可用，排除出口/网络因素。
- 与 KB#1159（/rpc/ 段前缀 403 为全局路径规则，EA-JPN/EA-SGP/EA-HKG 三簇一致）吻合，并扩展到 ws+XFH 载体与 5 种变形。
- 因此 feature_chat 的 body.spotUid、insert_conversation_message 的 conversationAnchorUid 是否缺归属校验属**未测**，既未证实也未证伪。

## 后续可走的路
1. 内网直连：OpenAPI `servers: http://172.17.233.139`，`/rpc/**` 在 spec 中 security 为空；拿到 SSRF/内网立足点后直接 POST `http://172.17.233.139/rpc/feature_chat` 与 `/rpc/insert_conversation_message`，完全绕开 CW。
2. 新网关路由：找一条不含 `/rpc/` 字面段、但 nginx 重写到同一 handler 的 location。
3. 回检触发：新构建 / 新边缘规则 / 新边缘载体（不共用该路径规则）。