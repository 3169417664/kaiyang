## 配方（实测可复现，执行机 ARTEX，2026-11-14 15:55-16:46Z）
1) 平台 JWT：POST /v2/auth/login（email/password）→ 200 Set-Cookie token=<RS256 JWT ~2.6h>（curl_cffi chrome131 + 先 GET https://thrill1111.com/ 预热过 Fastly，trust_env=False）。
2) Stream token：POST /chat/v1/chat/token 换（i2766 产物 30 天有效可复用，user_id=publicId）。
3) WS 通道不适用：wss://ws.chat.stream-io-api.com/connect → NXDOMAIN（DNS 不存在）；免挑战 101 配方（#2703）是 Thrill 自家 Centrifuge（ws1-4.thrill1111.com），不覆盖 Stream 侧。
4) REST 轮询：POST https://chat.stream-io-api.com/channels/public_chat/{id}/query?api_key=4d8wr6n7rwmy，头 Authorization=<stream jwt> + stream-auth-type: jwt，体 {"state":true,"messages":{"limit":50,"created_at_after":"<ISO ts 游标>"}} → 201，messages 升序；GET .../messages 报 400 "ids is a required field"（该端点只按 id 批量取，别用）。3.35s/请求 4 频道轮转，全程零拦截。
5) RAIN 形态：普通用户消息 text={"type":"RAIN","data":{"playerId","fromUsername","toUsernames":[usernames],"cryptoCurrency","cryptoAmount"}}；toUsernames 是 username 不是 publicId；服务端仅对名单内用户自动入账。

## 实测数据（15:56-16:46Z 窗口）
- 303 条消息入档；RAIN×2（16:03 10人、16:07 3人，均 from savethewilly），均不含自号 username probex7k2vault；历史基线 i2776（5天 7931 条消息）：RAIN JSON 广播约 6 条/5 天，General+Sports 各半。
- code 明文命中 0/303：唯一候选 "hello" 为 moderator 打招呼误报。moderator 原话（基线）："not allowed to share codes here, you can find them from thrill daily drops on telegram"——code 真源=Telegram drops 频道，非站内聊天。
- 自号钱包 4 次对照（baseline+routine×3）全程全币种 0E-18；提现线未触发，未到账（如实记未成功）。

## 给规划者
- code 线换入口：定位 thrill 官方 Telegram drops 频道（公开 t.me）做监控——执行机已有并行 worker 进程 tg_listen.py（60 分钟盒，16:29Z 起）疑似在跑此线，勿重复派。
- claim 前置疑点：聊天用户自述 "with 2.6k wager ... cant claim a single code"（#2791 另见 409 code_not_found）——即便拿到真 code，零 wager 自号可能仍被业务前置挡。
- RAIN 侧若要被点名单：需在发起者发起瞬间在线且被选中（随机名单），不可靠。

## 证伪条件
若任一频道消息流中再次出现明文 cash-drop code 且 claim 200/201，或 RAIN 名单开始覆盖全量在线用户而非 3-25 人随机名单，则本负情报作废。