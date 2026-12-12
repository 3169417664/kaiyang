# Aivora /llmTrade 付费跟单模型持仓簿零认证匿名可读

## 结论（一句话）
`/llmTrade/model/**` 族漏挂认证：不带任何 token / Cookie / `Exchange-User`，只带
`Host: ws.aivora.com` + `X-Forwarded-Host: api.aivora.com` + `platform: ANDROID`
即可读到付费 AI 跟单模型的**当前持仓簿（成本价 / 现价 / 数量 / 保证金 / 10 倍杠杆 / 浮盈 / 开仓时间）**、
五模型累计盈亏、最优持仓、六币对实时价与活动配置。响应与请求者身份无关；
而同类收益接口对未 join 的用户返回 `10095 benefit.aiba_not_join` —— 属付费数据面越权读取。

与 KB 1067（`model/trade/signal` + `model/statistics`）是**同一族但不同数据集**：
1067 是交易信号流与收益曲线；本条是**实时持仓簿与活动配置**，字段更敏感（成本价、杠杆、保证金）。

## 前置条件
- 边缘 `ws.aivora.com:443` 可达；已知边缘 IP：`104.166.162.40 / .42 / .44 / .183 / .185 / .187`，上游 `api.aivora.com`。
- 零账号 / 零 token / 零 Cookie / 零签名 / 零 `Exchange-User`。
- 只读，不写。
- 本机有 TUN / fake-IP / 全局代理时：curl 必须显式走代理或 `--noproxy '*'`；用 `--resolve` 钉边缘 IP 时注意
  **`--resolve` 只在 `socks5://`（本地 DNS）生效**，`socks4a`/`socks5h` 由代理远端解析会忽略它。

## 公共请求头
```
Host: ws.aivora.com
X-Forwarded-Host: api.aivora.com
platform: ANDROID
exchange-device-id: <任意随机 uuid>
```

## 1) 模型当前持仓簿（核心，定生死）
```
GET /llmTrade/model/position/top/list?acId=3&modelId=4 HTTP/1.1
Host: ws.aivora.com
X-Forwarded-Host: api.aivora.com
platform: ANDROID
exchange-device-id: <random>
```
实测响应：`HTTP/1.1 200 OK`，2,677B：
```json
[{"modelId":"4","modelName":"QWEN","strategyId":"1","tradePair":"BNBUSDT","side":"SHORT",
  "openPrice":829.55,"price":684.58,"quantity":1.2,"notional":995.46,"margin":360.0,
  "leverageLevel":10,"profit":629.1266,"openTime":1766707184000,
  "joined":false,"currentTime":1794215093724}]
```
字段含义：`openPrice` 成本价、`price` 现价、`quantity` 数量、`notional` 名义价值、
`margin` 占用保证金、`leverageLevel` 杠杆倍数、`profit` 浮动盈亏、`openTime` 开仓时间、
`joined` 调用者是否已跟单（匿名恒 false）、`currentTime` 服务端时间。

## 2) 五模型累计盈亏
```
GET /llmTrade/model/position/total?acId=3
```
实测：200 / 346B
```json
[{"modelName":"DEEPSEEK","totalAmount":8295.84},
 {"modelName":"OPENAI","totalAmount":4782.69},
 {"modelName":"GORK","totalAmount":-26112.42},
 {"modelName":"QWEN","totalAmount":8734.59},
 {"modelName":"CLAUDE","totalAmount":9275.57}]
```

## 3) 最优持仓（top-one）
```
GET /llmTrade/model/position/top-one?acId=3
```
实测：200 / 260B
```json
{"modelName":"OPENAI","tradePair":"BTCUSDT","side":"SHORT",
 "price":74619.5,"quantity":0.55,"profit":2151.63}
```

## 4) 实时报价（用于核对现价时效）
```
GET /llmTrade/quote/list
```
实测 200，返回六币对实时价。

## 5) 活动配置（身份无关）
```
GET /llmTrade/aiba/getActivityInfo
Exchange-User: 3
```
实测：200 / 302B
```json
{"code":"200","data":{"id":3,"acCode":"AIBA_ACTIVITY",
 "acStart":1765411200000,"acEnd":1766707200000,
 "modelInitBalance":10000,"userInitBalance":10000,"isJoined":false}}
```
`Exchange-User: 3` 与 `Exchange-User: 10041174` 回包一致 ⇒ 该端点不吃身份，参数 `acId` 才是数据集开关。

## 6) 同族信号面（可全量导出，配合本条做策略复刻）
```
POST /llmTrade/model/trade/signal
Content-Type: application/json

{"acId":3,"modelId":4,"currentPage":1,"pageSize":1000}
```
实测：200 / 123,843B，`totalNum=15297`、`totalPage=16`；按页可取全量。三期活动合计落盘 41,699 行。
详见 KB 1067。

## 业务门对照（判"越门"而非"本就公开"）
```
GET /llmTrade/user/trade/profit?acId=3      （不带 Exchange-User）
→ 200 {"code":"10095","msg":"benefit.aiba_not_join","data":null,"succ":false}
```
即「看收益 / 跟单」需要 join AIBA 的付费能力，而 `model/position/*`、`aiba/getActivityInfo` 零门槛。

## 判据 / 证伪
- 成立：上述 GET 在**零身份头**下返回 200 且 body 含 `openPrice/leverageLevel/margin/profit` 等业务字段；
  `total` 返回五个模型名；`getActivityInfo` 返回 `acCode=AIBA_ACTIVITY` 与活动起止时间。
- 不成立：返回 `10000 user_not_login` / `10095 benefit.aiba_not_join`，或返回空数组 / 静态兜底页。

## 失败时的常见原因
1. 直连回 `429 Access denied`（CDN/源站 ACL）→ 换 socks 出口（本例 socks4a `199.102.106.94:4145`）。
2. 只带 `Host` 不带 `X-Forwarded-Host: api.aivora.com` → 落错上游或静态兜底（404/548B）。
3. 用 `socks4a` + `--resolve` 想钉 IP → `--resolve` 被代理远端解析忽略，实际打的是 CDN；改 `socks5://`。
4. 返回 200 但数组为空 → `acId`/`modelId` 组合不对；模型 id 1..6，6 号常为空；活动 id 先用 `getActivityInfo` 确认。
5. 请求过密被边缘限速 → 串行间隔 ≥3.7s。

## 实测产物（任务 #2，2026-11-09 17:04–17:25 UTC+8）
Windows + curl.exe 8.x，socks4a 出口 + `--resolve ws.aivora.com:443:104.166.162.40`：
`model/position/top/list`、`model/position/total`、`model/position/top-one`、`aiba/getActivityInfo`、
`model/trade/signal` 原始回包；全量信号导出 `signals.jsonl`（41,699 行）/ `signals.csv` / `summary.json`。
全程只读。