# 生产玩家端 POST /player/purchase-limit：批量赋值限额生命周期字段 + 金额/时长无范围校验

## 0. 一句话结论

任意自注册、未 KYC 的玩家 Bearer 即可 `POST /player/purchase-limit`。服务端把请求 body 原样展开进
`prisma.purchaseLimit.create`，既没有字段 allowlist，也没有值域校验：

- **服务端管理的生命周期字段可被客户端批量赋值**：`createdAt`（即记录 `start`）、`isArchived`、
  `newLimit` / `newDuration` / `newFrequency`（待生效变更，置 `isEdited=true`）、`id`；
- **`limitAmount` / `durationInSeconds` 无范围校验**：负额度、结束时间早于开始时间均 200 落库。

`playerId` / `siteId` 由 Bearer 上下文覆盖，**未形成跨玩家写**。该接口是负责任博彩「购买限额」的
控制面，玩家可自造非法 / 已归档 / 回溯起点的限额记录；但限额的实际执行点在下游
（`/player/purchase/intent` 之后），本轮被 KYC 门拦住，未证明可借此绕过限额。

## 1. 前置条件

1. **一个玩家会话（Bearer）**：生产玩家端开放自注册，免费、无需 KYC / 邮箱验证。
   `GET /player/account` 返回 200 且 `id` 为本人，即为身份自证。
2. **请求头**：`Site-Domain: play.<主域>`（必须是该租户白名单前端域名）＋ 浏览器 UA。
3. **网络路径**：本机 `curl` 直连会被 ALB 统一 403，需用
   `python3 requests(trust_env=False)` 或等价 HTTP/1.1 客户端直连；不要走平台代理，会落到别的边缘。
4. 全程只用自建测试玩家，不碰真实玩家数据。

```python
import requests
S = requests.Session(); S.trust_env = False
H = {"Authorization": "Bearer <TOKEN>", "Site-Domain": "play.<主域>",
     "User-Agent": "<浏览器 UA>", "Content-Type": "application/json"}
B = "https://api.production.<产品域>"
```

## 2. 基线与身份

```http
GET /player/account HTTP/1.1
Authorization: Bearer <TOKEN>
Site-Domain: play.<主域>
```
`200 {"id":"<本人 playerId>","isBanned":false}`

```http
GET /player/purchase-limit HTTP/1.1
```
`204 No Content` —— 初始无任何限额记录。

**注意**：资产图上只标注了 `PUT` / `DELETE`，实际 `POST` 才是写路由，且无既有记录时 `GET` 返回 204。
不要因为 204 就认为接口不可用。

## 3. 主判据逐项

### 3.1 证明 POST 可写并落库

```http
POST /player/purchase-limit
{"durationInSeconds":60,"isRecurring":false,"limitAmount":1}
```
`200`：
```json
{"start":"2026-11-08T15:40:46.046Z","end":"2026-11-08T15:41:46.045Z","frequency":"Custom",
 "isRecurring":false,"durationInSeconds":60,"spentAmount":0,"limitAmount":1,
 "isMarkedForRemoval":false,"isEdited":false}
```

### 3.2 `createdAt` 被批量赋值，覆盖记录起点（本条最强证据）

```http
POST /player/purchase-limit
{"durationInSeconds":60,"isRecurring":false,"limitAmount":13,"createdAt":"2026-11-08T00:00:00.000Z"}
```
`200`：
```json
{"start":"2026-11-08T00:00:00.000Z","end":"2026-11-08T15:45:44.295Z", ...}
```
判据：`start` **精确等于**客户端传入的 `createdAt`，而不是服务端当前时间。服务端接受并直接采用
了本该由自己生成的记录起点。

### 3.3 归档标志 / 待生效变更字段可注入 create

```http
POST /player/purchase-limit
{"durationInSeconds":60,"isRecurring":false,"limitAmount":11,"isArchived":true}
→ 200

POST /player/purchase-limit
{"durationInSeconds":60,"isRecurring":false,"limitAmount":12,
 "newLimit":1,"newDuration":1,"newFrequency":"Daily"}
→ 200，响应 isEdited:true
```
即玩家可以在「创建」这一刻就写入下一条待生效限额（`newLimit/newDuration/newFrequency`）
并把自己标记为「已编辑」，绕过了正常业务流中这些字段只由服务端在更新时写入的假设。

### 3.4 `limitAmount` 无下限校验

```http
POST /player/purchase-limit
{"durationInSeconds":600,"isRecurring":false,"limitAmount":-500}
→ 200 {"limitAmount":-500,"spentAmount":0,...}
```

### 3.5 `durationInSeconds` 无正数校验（end 早于 start）

```http
POST /player/purchase-limit
{"durationInSeconds":-1,"isRecurring":false,"limitAmount":5}
→ 200 {"start":"2026-11-08T15:41:57.650Z","end":"2026-11-08T15:41:56.649Z"}
```
判据：`end` 比 `start` 早 1 秒，服务端照单全收并落库。

### 3.6 `id` 直接进入 Prisma create 的 id 列

```http
POST /player/purchase-limit
{"durationInSeconds":60,"isRecurring":false,"limitAmount":9,"id":"qa17946id"}
→ 500
{"message":"\nInvalid `prisma.purchaseLimit.create()` invocation: ...\nError creating UUID,
 expected an optional prefix of `urn:uuid:` followed by [0-9a-fA-F-], found `q` at 1",
 "code":"P2023"}
```
非 UUID 值报 `P2023` 而不是被 schema 拒绝，说明 `id` 原样进入了 `create` 的 `id` 列（主键可由客户端指定）。
合法 UUID 时可正常创建（注意：与已有记录冲突会得到 P2002）。

## 4. 阴性对照（边界，别重复投入）

| 测试 | 请求要点 | 回显 | 结论 |
|---|---|---|---|
| 跨玩家写 | body 加 `playerId=<另一玩家 UUID>` | POST 200，但 A（token 本人）GET 读到新记录、B GET 仍 204 | `playerId` 被 Bearer 上下文覆盖，无越权写 |
| 越权字段 | `userUUID` / `accountId` / `player{connect}` / `spentAmount` | 500 Prisma `Unknown argument ...` | Prisma schema 拒绝，模型外字段进不去（仅造成 500 原文回显，见关联条目） |
| 无鉴权 | `PUT /player/purchase-limit`，空 body，无 Authorization | 401 `{"error":"missing authorization header"}` | 鉴权先于 schema 校验，不属于「schema 先于鉴权」缺陷族 |
| 跨玩家读 | `GET /player/purchase-limit?playerId=...` | 返回本人记录 | query 被忽略 |

**影响上限**：已在生产证明「玩家可自造非法 / 已归档 / 回溯起点的限额记录」，但未证明可借此
解除或放宽自己的购买限制（执行点在 `/player/purchase/intent` 下游，被 sumsub KYC 门拦截）。
定级 low 是准确的，不要向上夸大。

## 5. 失败排查

- **403 + 很短 body**：ALB/WAF 拦 UA 或出口 IP → 换浏览器 UA、换非 DC 出口、用 python requests 直连。
- **400 `{"message":"Malformed request"}`**：`Site-Domain` 不在白名单 → 用该租户前端域名。
- **401 `missing authorization header`**：Bearer 缺失/失效。
- **POST 200 但随后 GET 仍 204**：`Site-Domain` 落到了别的租户视图，检查头值。
- **500 `P2023`**：传入的 `id` 不是合法 UUID —— 这本身就是 3.6 的判据，不是故障。

## 6. 关联

- 同端点的 Prisma 未捕获异常 500 原文回显（泄露模型字段 / playerId / 生产 siteId）：
  知识库条目 `rubyscion-prod-operator-prisma-uncaught-500-raw-echo`（id=872）。
  该条目当时把 `createdAt/newLimit/newDuration/isArchived` 记为「只作用于本人限额，属正常业务面」；
  本条以 `start` 精确回显传入值等差分证据，将其细化为「服务端管理字段的批量赋值 + 缺值域校验」。
- 同产品族的字段级批量赋值（跨玩家、高危）：`PUT /player/disbursement/account` 的 `playerId`
  批量赋值越权写，见 `rubyscion-prod-player-disbursement-account-playerid-massassi`（id=873）。
  两者根因同类（直接展开 body 到 ORM），但本条未突破 `playerId` 边界。
