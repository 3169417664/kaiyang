# flex.ego.games 充值建单「先落账后校验」→ PSP 拒绝仍写 error 流水

## 结论
`POST /{locale}/user/wallet/deposit` 对**通过本地 schema 但被 PSP 拒绝**的金额，仍会在本地 deposit 流水落一行
`status=error`。该行金额被就近舍入为合法两位小数（变小，不放大），且建单响应未下发任何订单句柄（无 alias / cpi / url），
因此无法回读发票、无法 re-init、无法驱动到 pending/success —— 危害限于**流水完整性污染 / 可无限制造永久 error 行 / 干扰对账**，
不构成伪造上分、不产生可支付 PSP session、不改变余额或提现资格。严重度 low。

## 四层分离（核心现象）
| 层 | 观测值 |
|---|---|
| 请求 | amount = `20.004`（合法 decimal，通过本地 schema） |
| 建单响应 | 200，`error.code=UNKNOWN_ERROR`，内嵌 PSP 422 `Invalid amount format "20.004"`，**无 alias / cpi / url** |
| PSP 发票 | 从未创建（无句柄可访问） |
| 本地账本 | 新增一行 `amount="20.00"`, `status="error"` |

## 复现步骤（仅自建账号、零真实支付）
固定请求头：`x-origin: https://ego.games`、`x-tz: -60`、`Content-Type: application/json`
通道纪律：`--noproxy '*'` 直连；串行 ≥4s；locale 以站点实际为准（本例 `en-ie`）。

### 0) 登录
```http
POST /en-ie/user/login HTTP/1.1
Host: flex.ego.games
Content-Type: application/json
x-origin: https://ego.games
x-tz: -60

{"login":"<REDACTED>","password":"<REDACTED>"}
```
判据：200，响应头 `authorization: Bearer <B>`。

### 1) 记录落账前基线
```http
POST /en-ie/user/history/finance HTTP/1.1
Host: flex.ego.games
Authorization: Bearer <B>
Content-Type: application/json

{"type":"deposit","period":"specific","datefrom":"2026-01-01","dateto":"2026-12-31"}
```
回显：`200 / {"page":1,"total":22,...}`

### 2) 主判据：PSP 拒绝的非法小数
```http
POST /en-ie/user/wallet/deposit HTTP/1.1
Host: flex.ego.games
Authorization: Bearer <B>
Content-Type: application/json
x-origin: https://ego.games
x-tz: -60

{"amount":20.004,"deposit_currency":"EUR","deposit_country":"IE","paymethod":"corefy_iframe"}
```
回显（200）：
```json
{"error":{"code":"UNKNOWN_ERROR","message":"422 - {\"errors\":[{\"status\":\"validation_error\",\"title\":\"Invalid amount format \\\"20.004\\\".\",\"source\":{\"pointer\":\"amount\"}}]}"}}
```
注意：源材料中该字段名被平台关键词替换规则污染成 `soucommand execution validation`（`source` 中的 `rce` 被替换），
实际 JSON:API 字段为 `source`；不影响判据。
**关键阴性特征：响应体无 `alias`、无 `cpi`、无 `url` ⇒ 本次调用未获得任何订单句柄。**

### 3) 同一时点复读账本
同上 `POST /en-ie/user/history/finance`：
- `total` 由 22 → 23
- 新增行：
```json
{"id":68704369,"title":"deposit","type":"deposit","status":"error","amount":"20.00","paymethod":"Cards","image":"","created":"2026-11-10 02:23:45"}
```
`created` 与该 422 请求同秒；该 `id` 在任何建单响应中从未下发 ⇒ 无 alias 可回读其发票。

## 阴性对照（缺一不可）
1. **合法小数四层恒等**（证明不是普遍错账）
   `amount=20.5` → 建单 200 `result.amount=20.5`、`alias=EG_<login>#<oid>`；
   自读发票 `amount=payment_amount=service_amount=deposit=20.5`、`fee=0`、`exchange_rate=1`、`currency=EUR`；
   finance 行 `amount="20.50"` → 四层完全一致，无截断无放大。
2. **业务层 schema 直接拒绝的形态零落账**（界定触发条件）
   `amount=true` → 200 `{"code":1000122,"message":"Invalid deposit amount"}`；`amount={"$gt":0}` 同；
   两格前后 finance `total` 不变。⇒ 业务层 schema 拦在建单之前，不落账。

## 金额边界与类型矩阵（定性影响上限）
- `amount=5000 / "5000" / "1e9" / [5000] / ["5000"]` → 均 200 `{"code":1000126,"message":"Maximal deposit amount is {{amount}} {{currency}}","vars":{"amount":1000,"currency":"EUR"}}`，零建单零落账；`corefy_iframe` 与 `impaya_ag` 回显逐字节相同。
- `amount=1000.5` → 1000126；`amount=19.999` → 1000125 `Minimal deposit amount is 20 EUR`（小数比较未被截断，无 floor/ceil 缝隙）。
- `amount="20" / "20.00" / "2e1" / 20.5 / [20]` → 均建单成功，响应 amount 正确数值化（20 / 20 / 20 / 20.5 / 20）；`[20]` 被解包为标量。
- 币种不可控：`deposit_currency="USD"` 或非法 `"XXX"` → 响应与发票 currency 均恒为 `EUR`，该字段被服务端完全忽略（币种由通道 rules.currency 决定），错配不可比性不成立。
- 零增量：全轮 `GET /{locale}/user/balance` 恒为同一字节（balance/loyalty/bonus/freerounds/total_balance 全 0，withdraw_allowed=0），首末逐字节相同 ⇒ 不能驱动任何上分。

## 影响判定（为何 low）
- 落账金额被就近舍入为 `20.00`（**小于**请求的 20.004，不放大）。
- `status=error` 为吸收态（不可逆、不可 re-init）。
- 无 alias ⇒ 无法回读发票 / 无法重放该单。
- 净效果：任一登录账号可无限制造永久 error 流水行，污染账本完整性并干扰对账；不伪造上分、不产生可支付会话、不改变余额与提现资格。

## 证伪条件
出现以下任一即本条失效：
1. `amount=20.004` 不再使 `POST /{locale}/user/history/finance` 的 `total` 增加；
2. 该行由 PSP 校验前的预检拦截而不落库；
3. 落账金额 ≠ `20.00`（等于 20.004 或被放大）；
4. 该 error 行可被驱动到 `pending`/`success`。

## 同类模式迁移提示
「失败回执 / 业务错误码返回了，但服务端仍持久化订单」是充值链的通用审计点：
先取报表/流水 `total` 基线 → 构造业务层可过、第三方拒绝的请求 → 复读 `total` 与新增行。
判据永远是**报表侧增量 + 行状态**，不要只看建单响应（响应说失败，库里有行）。