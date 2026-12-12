# Pionex 遗留 activity-api 排行榜匿名读取（getActivityRankList, authType=None）

## 0. 一句话结论

旧版 pay 前端 SDK 的 `GET /activity-api/{activity}/rank` 在当前 www/accounts 构建中已无任何引用，
但服务端仍注册该路由、边缘 APISIX 未为其挂鉴权插件（客户端代码里 `authType = AuthType.None`），
**匿名无凭据**一次请求即返回该活动排行榜 Top100 的 `rank/nickname/score/score_type/order_symbol/order_direction/order_leverage/updated_at`。

等级 low：数据为昵称级公开榜单，不含 uid、邮箱明文、金额、余额、持仓量。
价值在于账号存在性探测（部分 nickname 直接是掩码邮箱）+ 交易行为侧写。

## 1. 前置条件

- 访问路径：`br.pionex.com:443`（CloudFront → Apache APISIX 3.13.0 → Envoy → Go/Gin 后端）。
  响应带 `x-envoy-upstream-service-time`、`x-amz-cf-pop`，可证明真回源。
- **必须显式带 `Host: www.pionex.com`**；直连 `https://www.pionex.com/...` 会吃 Cloudflare 托管质询。
- 无需 Cookie / Authorization / token / Referer。
- 单线程，≤1 req/3s，只读 GET。
- 需要至少一个「真实且当前有榜单」的活动 key：从公开 `/activity-api/activity_banner/list`
  的 `redirect_url`（形如 `/activities/.../<KEY>`）或历史活动落地页取；`<activity>` 段为通配，
  任意串都会命中 handler（只是返回空列表）。

## 2. 核心请求

```http
GET /activity-api/Futures-Grid-S11/rank?rank_type=1&top_n=100 HTTP/1.1
Host: www.pionex.com
User-Agent: <UA>
Connection: close
```
（TLS 连 `br.pionex.com:443`，SNI = `br.pionex.com`）

响应：

```http
HTTP/2 200
content-type: application/json; charset=utf-8
server: APISIX/3.13.0
x-envoy-upstream-service-time: <ms>
```

```json
{"code":0,"message":"ok","data":{
  "activity_key":"Futures-Grid-S11","rank_type":1,
  "list":[
    {"rank":1,"nickname":"<nick1>","score":2.696931,"score_type":"roi",
     "order_symbol":"<SYM>.PERP","order_direction":"long","order_leverage":20,"updated_at":<ts>},
    {"rank":2,"nickname":"a***b@gmail.com","score":1.420148,"score_type":"roi",
     "order_symbol":"<SYM>.PERP","order_direction":"long","order_leverage":20,"updated_at":<ts>}
  ],
  "user_ranking":null}}
```

实测统计：100 条，19 条 nickname 为掩码邮箱形态，16 个 distinct 合约标的，杠杆 4–20；
响应约 17KB，重复请求逐字节一致（可做取证基线）。

## 3. 判据（四条都过才算成立）

1. `200` + `code=0` + `data.activity_key` 回显请求的 key + `list` 长度 = `top_n`（≤100）；
2. 全程无任何凭据即拿到 `nickname` 等用户维度字段；
3. `top_n=101` → `400`，`message` 含 `Key: 'RankingReq.TopN' Error:Field validation for 'TopN' failed on the 'lte' tag`
   —— 证明同一强类型 handler，且单次硬上限 100；
4. 负向对照 `/activity-api/common/<KEY>/rank` → `404` / 18B `404 page not found`
   —— 排除"任意路径都回数据"。

## 4. 可利用性边界（已逐项实测，别重复投入）

| 测试 | 请求 | 结果 | 结论 |
|---|---|---|---|
| 对象级绑定 | `&uid=1` / `&user_id=1&account=<nickname>` | 200，与基线逐字节一致，`user_ranking:null` | 参数被忽略，无 IDOR |
| 数据分区 | `rank_type=2` / `rank_type=3` | 200 但 list 空 | 无其它数据分区 |
| 参数校验 | `rank_type=0` / 缺 `rank_type` | 400 `RankingReq.RankType required` | 强类型绑定，无注入/绕过 |
| 放大 | `top_n=101` / `1000` | 400 `'lte'` tag | 单请求硬上限 100，响应无分页字段 |
| 批量规模 | 16 个真实活动 key 采样 | 仅个别活动有榜单 | 导出量取决于「有活跃榜单的活动数」，不是 key 空间 |
| 负向对照 | `/activity-api/common/<KEY>/rank` | 404 18B Go404 | 排除任意路径兜底 |
| 写路径 | `POST` 同路径 | `accessToken not found` | 无写面 |

只读 GET + 强类型参数，不回令牌/Cookie、无执行原语，无法据此进入后台、拿 PII 明文、
改余额、提现或接触私钥。

## 5. 同族联动

`/activity-api/common/{activity}/reward_record`（另立条目）匿名返回 91~100 条
`{lottery_key, account(掩码), reward_id, origin_reward_id, timestamp, count}`。
与 rank 叠加可对单个活动构造约 200 条用户侧写（昵称/掩码邮箱 + 领奖时间 + 合约方向/杠杆）。

上游侦察线索见同组件条目：`/activity-api/{activity}/rank` 缺参时回显 `RankingReq` 结构体
（`pionex-activity-api-orphan-rank-common-struct-leak`），本条是它的下一步——用
`rank_type=1&top_n=100` 落到了真实数据。

## 6. 失败时的常见原因

| 现象 | 原因 |
|---|---|
| Cloudflare 质询页 / 403 HTML | 没走 br 边缘，或 Host 不是 `www.pionex.com` |
| 404 / 18B `404 page not found` | 路径形态不对（`common` 前缀无此路由），或已下线 |
| 200 但 `list:[]` 且 `activity_key` 正确回显 | 该活动当前无榜单数据，换 key |
| 400 无 `Key: 'RankingReq...'` 文案 | 命中统一错误中间件，handler 可能已下线 |
| 429 / 连接重置 | 请求过快，降到 ≥3s/req |

## 7. 修复建议

1. APISIX 下线遗留路由 `/activity-api/{activity}/rank` 及 `/activity-api/common/*` 孤儿前缀；
   若业务需要，改为活动 key 白名单。
2. 清点所有 `authType=None` 的历史 pay SDK 路由，按"当前构建是否仍引用"逐一回收。
3. 榜单字段最小化：昵称改脱敏展示名，禁止回显邮箱前缀；个人排名必须走登录态会话解析，不接受客户端 uid。
4. 边缘对 `/activity-api/*` 加限速与 bot 规则，阻断批量爬取用于账号枚举。
