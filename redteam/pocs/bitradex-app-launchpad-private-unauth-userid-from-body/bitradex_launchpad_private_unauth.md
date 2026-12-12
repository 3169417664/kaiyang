# app.bitradex.ai /v1/launchpad/private/** 未认证直达业务层

## 结论

同一 Spring Cloud Gateway 后面挂着多个微服务，`/v1/launchpad/private/launchpad/**` 是 `/private`
命名空间里**唯一**没有登录校验的一段：
- 匿名请求（无 `Authorization`、无 `user-id`/`account-id` 头）能穿过网关进入 controller；
- 缺参数时返回应用层异常或 Spring Bean Validation 错误，而不是 401/499；
- 完整契约请求会进入下游数据层（表现为 36–38s 后 Cloudflare 504），而不是 401；
- 身份字段 `userId` 直接取自 body/query，而不是从 token 解析 → 具备 IDOR 读写形态。

同期同网关 `/v1/risk/private/*`、`/v1/user/private/*`、`/v1/future-u/user/common/download-private`
匿名一律立即 401，排除了"整张网关都不鉴权"的解释。

**注意定级边界**：本环境目标后端数据层故障，所有真数据查询都是 504 或"系统异常"，
未取到任何真实业务数据。所以已证实的是"未认证可达业务层 + 潜在 IDOR 读写"，
数据泄露/资金操作尚未成立（medium）。

## 前置条件

- 能直连 `app.bitradex.ai:443`（走 `www.bitradex.ai` 前置部分路径会被 444 掉）。
- 浏览器或移动端 User-Agent（缺 UA 可能被 Cloudflare 456）。
- 不需要任何账号、token、Cookie。
- 限速 ≥3s/请求；本类探测有 36–38s 的长尾（504），并发会放大网关压力且污染判据。
- **不要带 `user-id` / `account-id` 头**：本网关对非空 `user-id` 统一返回
  `{"code":499,"msg":"Illegal request."}`，会掩盖真实结论。

## 复现步骤与判据

### 1) 匿名缺参 → 应用层异常（最关键的一步）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sk --noproxy '*' -A "$UA" -m 20 \
  'https://app.bitradex.ai/v1/launchpad/private/launchpad/subscriptions?page=1&pageSize=10'
```

实测回显（1.2s）：

```json
{"code":-1,"msg":"系统异常","data":null}
```

判据：**HTTP 200 + 应用层 code:[-1] + 毫秒级/1s 级快速返回**。
若被鉴权，这里应是 `{"code":401,"msg":"Login expired, please retry",...}`。

补充形态（历史同源，i11945）：匿名空 body POST 两个写端点 → 1.3s 返回
`{"code":-1,"msg":"must not be null"}`，即 **Spring Bean Validation 先于任何鉴权执行**。
这是最干净的"到达 controller"证据。

### 2) 匿名带 userId → 被送进下游数据层

```bash
curl -sk --noproxy '*' -A "$UA" -m 60 \
  'https://app.bitradex.ai/v1/launchpad/private/launchpad/subscriptions?userId=999999999999797&page=1&pageSize=10'
```

实测：HTTP 504，`origin_gateway_timeout`，37.1s。

判据：**504 本身不是漏洞证据**（可能是网关超时）。它是证据的前提是配合第 1 步：
第 1 步已证明"匿名能进 controller"，那么第 2 步的 504 说明请求真的被转给了下游，
而不是在网关层被 401/499 拦下。同时用有效 token 打同一路径应得到**逐字同构的 504**
（本环境 36.6s 与匿名一致），即"匿名与登录态无 401 差分"——这正是缺鉴权的判据，
而不是"token 无效所以慢"。

### 3) 私有写端点的身份字段可被调用方任意指定

```bash
curl -sk --noproxy '*' -A "$UA" -m 60 -X POST \
  -H 'Content-Type: application/json' \
  'https://app.bitradex.ai/v1/launchpad/private/launchpad/subscribe' \
  -d '{"userId":999999999999797,"projectId":999999999,"currencyId":2,"amount":"0.00000001","clientOrderId":"artx-probe-1"}'
```

实测：HTTP 504，38.1s（未 401）。另一写端点
`POST /v1/launchpad/private/launchpad/invite/bind` body
`{"userId":999999999999797,"projectId":999999999}` → 504，37.8s。

**安全做法**：一律用不存在的 userId / projectId / amount=0.00000001 + 唯一 clientOrderId
做无副作用探测；不要打真实项目 id。

### 4) 阳性/阴性对照（必须做，否则结论不可信）

同网关、同为 `/private`、同样匿名：

| 路径 | 匿名结果 |
|---|---|
| `GET /v1/risk/private/withdraw/riskRule` | `{"code":401,"msg":"Login expired, please retry","msgInfo":{"template":"Token expire."}}` |
| `GET /v1/risk/private/freezeTotal` | 401 |
| `GET /v1/user/private/business/list` | 401 |
| `GET /v1/future-u/user/common/download-private/probe?busType=1` | 401 |
| `GET /v1/launchpad/private/launchpad/subscriptions` | 200 + 应用层异常 / 504 |

带有效 token（uid=<REDACTED>）打对照端点 → `{"code":0,"data":[...]}` 返回真实数据
（风控规则、businessCode 列表、VIP 费率等），证明 401 分支是鉴权逻辑而非服务故障。

## 常见失败/误判原因

1. **只拿到 504 就下结论**：504 可能是网关或后端故障，必须先用缺参请求拿到
   应用层错误/Bean Validation 错误，证明"能进 controller"。
2. **带了 `user-id` 头**：直接 499 Illegal request，看起来像被拦，实为自己加的。
3. **走了 www 前置**：部分路径 444，造成假阴性；直连 app 入口。
4. **缺 User-Agent**：Cloudflare 456，看起来像不可达。
5. **把 401 当普遍现象**：不测兄弟服务的 401 对照，就无法区分"单点缺鉴权"和
   "网关整体行为"。
6. **爬虫抓 JS 得出的路径未验证**：`/private` 前缀路径常带 path-parsing 差异
   （`private/launchpad/private` 这种双层前缀），少一段就落 SPA 回退或 404。

## 后续利用思路（待后端恢复后）

1. 等数据层恢复，用匿名 + 不存在的 userId 先测"不存在 id 返回空/报错"，
   再换真实 id 看是否返回他人订阅/邀请关系 → 确认读 IDOR。
2. `subscribe` / `invite/bind` 的写 IDOR 用两个自控账号 A/B 闭环：
   匿名请求里写 `userId=B`，然后以 B 登录回读，确认写生效（对比第 1 步的 504/成功码）。
3. 同时复查 launchpad 的其它 `private` 方法（`boost/products`、`boost/detail`、
   `subscription/detail`、`prepare`），它们的鉴权口径可能与 `subscriptions` 不同。

## 原始产物

`/opt/artex/data/tasks/7/i12087/`
- `probe.jsonl`、`probe_extra.jsonl`：逐请求 JSONL（tag/method/path/时间/状态/响应体）
- `probe_run2.log`：26 步 A(登录)/N(匿名) 对照矩阵
- `probe.py`、`probe_extra.py`：复现脚本
- 历史同源：`/opt/artex/data/tasks/7/i11945/probe.jsonl`

## 证伪条件

- launchpad 任意私有端点对匿名返回 `code:401`/499；或
- 匿名与有效 token 在同一路径上出现可区分的鉴权分支（如匿名 401、token 200）。
