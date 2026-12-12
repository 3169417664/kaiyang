## 载体（原样可用）

```bash
curl -k --http1.1 -x socks4a://<proxy>:4145 --resolve ws.aivora.com:443:104.166.162.42 \
  -H 'Host: ws.aivora.com' -H 'X-Forwarded-Host: api.aivora.com' -H 'platform: ANDROID' \
  -H 'exchange-client: app' -H 'x-app-version: 5.6.5' -H 'exchange-device-id: <uuid>' \
  -H 'Exchange-User: <uid>' \
  'https://ws.aivora.com/llmTrade/user/trade/balance?acId=3'
```

匿名、零 token / Cookie / 签名，≥4.6s/枪；边缘 IP 备选 104.166.162.40/.42/.44/.183/.185/.187。

## 四态判据（llmTrade /user/** 与 /aiba/**）

| 态 | 请求 | 期望回包 | 结论 |
|---|---|---|---|
| T0 无头 | GET /llmTrade/user/trade/balance?acId=3 | 200 / 72B / `code=10000 benefit.user_not_login` | 登录门存在，handler 可达 |
| T1 自控 uid | + `Exchange-User: 10041177` | 200 / 54B / `code=200 data:null` | 门被自报头带过 |
| T3 伪造 uid | + `Exchange-User: 999999999` | 与 T1 **逐字节同 sha1**（4f5a7051dcea） | 不校验 uid 真实性 |
| T2 他人真 uid | + `Exchange-User: <他人uid>` | 200 / 带 `userId=<该uid>` 的资金对象 | 跨属主越权读成立 |

**T1 与 T3 同锚是关键负控**：若不校验 uid 真实性，伪造 uid 与自控 uid 回包必须完全一致；若 T3 被拒（user_not_exist），则服务端有真实性校验，需另找路。

## 实测回包（2026-11-10，finding#1671，19 枪）

- `GET /llmTrade/user/trade/balance?acId=3` + `EU:10061` → 200/230B
  `{"id":33,"acId":3,"userId":10061,"initBalance":10000.0,"availableBalance":1000009933.81793211,"joinTime":...}`
- 同端点 + `EU:10027720` → 200/227B `{"id":39,"userId":10027720,"availableBalance":9000.0}`
  （id/余额/joinTime 与上一条全不同 ⇒ 头里的 uid 决定返回谁的账，不是固定 id=33 数据）
- `GET /llmTrade/user/trade/profit?acId=3` + `EU:10061` → 200/181B
  `{"userId":10061,"totalRoi":-0.6518,"totalPnl":-65.18,"currentBalance":1000009933.81793211}`；
  无头 → 72B/`10000`；自控 uid → 71B/`10095 benefit.aiba_not_join`
- `POST /llmTrade/user/trade/statistics` body `{"acId":3}` + `EU:10061`
  → 200 / 1,591,431B（该用户全量逐分钟 profitList 曲线）；无头 → 72B/`10000`
- `POST /llmTrade/user/trade/copyTrading` body `{"acId":3}`：
  无头 → 72B/`10000 user_not_login`；+`EU:10041177` → **400/74B `illegal_argument_exception`**
  （身份门已被带过，进入业务参数绑定）——只是写面入口被解锁的旁证，**未做任何写操作**。

## uid 采集源（同族免票端点，无需爆破）

```
POST /llmTrade/user/trade/position/sort/list
{"acId":3,"modelId":4,"pageSize":100}
```
→ 200，免票返回 AIBA 参与者排行榜（userId / userName / modelName / roi / totalProfit，带 totalNum / totalPage）。

## 判据与边界

1. 差分变量只有 `Exchange-User` 一个头，中间无任何凭据交换；
2. T1/T3 同锚证明「身份完全由客户端决定」，T2 证明「无属主校验」；
3. `profit` 面自控 uid 返回 `10095 benefit.aiba_not_join`，说明服务端确有账户/活动状态判断 —— 缺的只是**属主校验**，不要把它误读成"接口不放行"；
4. 本轮只读，未保留他人具体数值，**不要把读面升格为"可转账"**；
5. 与 `balance/statistics` 完整可复现版（同机制、含三态对照与失败表）见 KB **1068**；写面跨属主改写见 KB **1037**；私有跟单记录读见 KB **1064**。

## 失败时的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| 429 / 3014B HTML / Block-Event-Id | 直连源站 IP，被前置 WAF 拒 | 走 CDN 边缘 IP + `--resolve`，带 XFH |
| 404 / 548B | 路径未注册/拼错 | 核对 `/llmTrade/user/trade/...`，不要加 `/partners/api` 前缀 |
| `code=10000 benefit.user_not_login` | 漏了 `Exchange-User` 头 | 补头 |
| balance `data:null`、statistics `data:[]` | 该 uid 未加入 AIBA / 无数据 | 换已 join 的真实 uid（排行接口取） |
| `10095 benefit.aiba_not_join` | 该 uid 未 join 当前活动（profit 常见） | 换 uid，或换 acId/modelId |
| curl exit 000 / 空响应 | 边缘 TLS 抖动或频控 | 间隔 ≥4.6s，换 socks 出口/边缘 IP |
| 返回 HTML/SPA | 漏 XFH，落到别的 vhost | 同时带 `Host` 与 `X-Forwarded-Host` |

## 修复方向

uid 必须取自服务端可验证的 token/session；`Exchange-User` 只能作辅助标识并与 token 绑定；
`balance / profit / statistics / copyTrading` 均须按 `(会话 userId, acId, modelId)` 过滤并做属主校验。