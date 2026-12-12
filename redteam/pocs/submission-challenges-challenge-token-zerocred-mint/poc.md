# 零凭据签发「提交安全令牌」challenge_token

## 适用面
自研代充 / 卡券 / 兑换站，建单前存在「提交安全令牌（challenge）」前置；签发端点为 `POST /api/user/submission-challenges`，消费端点为 `POST /api/user/tasks`。该类平台前端通常先取 challenge 再建单，challenge 是唯一风控前置。

## 前置条件
- 零账号 / 零 Cookie / 零 Authorization / 零有效 CDK / 零真实上游 Session
- 直连：`curl -k --noproxy '*'`（平台抓包代理可能对该 host 无采集或改写响应）
- Header：桌面 Chrome UA + `Origin: https://<host>` + `Referer: https://<host>/`
- 串行 ≥6s；口令/写面不适用本条

## 步骤与判据

### 0) 阴性基线（必做：排除 WAF/网关统一拦截页）
```http
GET /api/user/__207nonexist HTTP/2
Host: <host>
```
期望 `404` + `application/json` + `{"detail":"Not Found"}`（约 22B）。后续所有「同形响应」都不能当业务结论。

### 1) 主判据：假 CDK + 伪造 Session 仍签发令牌
```http
POST /api/user/submission-challenges HTTP/2
Host: <host>
Content-Type: application/json
Origin: https://<host>
Referer: https://<host>/

{"redeem_code":"ZZPROBE-207-NOT-A-CARD",
 "token_input":"{\"user\":{\"id\":\"zzprobe207user\",\"email\":\"probe207@example.invalid\"},\"account\":{\"id\":\"zzprobe207acc\",\"planType\":\"plus\"},\"accessToken\":\"zzprobe207-invalid-access-token\",\"sessionToken\":\"zzprobe207-invalid-session-token\",\"expires\":\"2099-01-01T00:00:00.000Z\"}",
 "plan_type":"plus","is_renewal":false}
```
命中回显（HTTP 200 / 约 179B）：
```json
{"ok":true,"challenge":{"challenge_token":"<64位>","expires_in":3600,
 "account_email":"probe207@example.invalid","account_id":"zzprobe207acc"}}
```
判真三要素（缺一不可）：
1. `redeem_code` 是**库中不存在**的值仍返回 200 ⇒ 只做了长度 ≥6 的结构校验；
2. `token_input` 内 `accessToken` 为任意伪造字面量仍通过 ⇒ 不做上游 Session 真实性校验；
3. 回吐的 `account_email` / `account_id` 与请求体**逐字一致** ⇒ 是请求体反射，不是库内 PII，别当成数据泄露。

### 2) 边界收口：同一假 CDK 在任务端点被硬门拦
```http
POST /api/user/tasks
{"redeem_code":"ZZPROBE-207-NOT-A-CARD","token_input":"…同上…","plan_type":"plus",
 "account_email":"probe207@example.invalid","agreement_accepted":true,
 "email_verified":true,"challenge_token":"<上一步取得>","is_renewal":false}
```
期望 `400` / 约 28B：`{"detail":"兑换凭证不存在"}`。
作用：证明该 CDK 确实不存在，且第 1 步的 200 不是因为 CDK 合法；同时证明零凭据建单不成立、订单库写入面未命中。

### 3) 门禁顺序差分（同轮对照，别省）
| 变体 | 响应 | 结论 |
|---|---|---|
| `challenge_token` 改成随机伪造值 | 400 / 58B「提交安全令牌已失效，请重新提交」 | challenge 校验在位 |
| `token_input` JSON 缺 `accessToken` | 400 / 74B「token JSON 中未找到 access_token/accessToken/token 字段」 | 字段存在性优先 |
| 缺 `redeem_code` | 422 / `{"type":"missing","loc":["body","redeem_code"]}` | 必填 |
| `redeem_code=""` | 422 / `string_too_short`，`min_length=6` | 仅结构校验 |

⇒ 门禁顺序：`access_token` 字段存在性 → `challenge_token` 有效性 → `redeem_code` 存在性（→ 上游 Session 校验，未触达）。challenge 恰好是唯一可被零凭据铸造的一道。

### 4) 前端契约复核（有 bundle 时）
在入口 JS 中定位两个封装函数即可确认调用链：
```js
async function qne(e){const{data:t}=await Go.post("/user/submission-challenges",{...e,redeem_code:er(e.redeem_code)});return t.challenge}
async function jne(e){const{data:t}=await Go.post("/user/tasks",{...e,redeem_code:er(e.redeem_code)});return t.task}
```
建单逻辑恒为 `challenge = await qne(...)` → `await jne({... challenge_token: challenge.challenge_token ...})`，即 challenge 是建单唯一风控前置。

## 危害边界（如实）
- 成立：风控安全令牌可被任意人零成本无限铸造，且绑定邮箱/账号由请求方指定；`agreement_accepted` / `email_verified` 均为客户端自填。
- 不成立：零凭据建单 / 订单写入 / 凭证获取 —— `redeem_code` 是建单硬门（不存在即 400）。
- 回吐的 account_email 是反射值，不是库内 PII。

## 常见失败原因
1. **不做不存在路径基线** → 把 404/403 统一页当成「端点不存在」或「有鉴权」。
2. **用真实 CDK 验证** → 会掩盖「只校验长度」的事实；必须用库中不存在的值（≥6 字符）。
3. **用真实 Session** → 会掩盖「不校验真实性」；必须用伪造 accessToken。
4. **只打签发端点不看消费端点** → 容易把「可铸造令牌」误报成「可建单」；必须用 `/api/user/tasks` 做边界收口。
5. 邮箱用真实域名可能触发外发/风控，统一用 `example.invalid`。