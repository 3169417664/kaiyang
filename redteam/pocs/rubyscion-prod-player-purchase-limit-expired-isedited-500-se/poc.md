# 生产玩家端 /player/purchase-limit：过期记录 + 待生效编辑导致 GET/PUT/DELETE 永久 500（购买限额自锁）

## 0. 一句话结论

`POST /player/purchase-limit` 建一条短周期限额后，用 `PUT` 提交「待生效修改」（服务端把记录标记
`isEdited=true`，但 `start/end` 仍是旧值）。等该记录的 `endDate` 过期，读取路径对空值调用
`.toISOString()` 抛未捕获 TypeError：

- `GET` / `PUT` / `DELETE` 全部返回固定 **91 字节 500**
  `{"message":"Cannot read properties of null (reading 'toISOString')","code":"UNKNOWN_ERROR"}`
- **`DELETE` 也 500** → 脏行无法经 API 删除，玩家被自锁在「购买限额」功能外；
- `POST` 仍可新建，但 `GET` 会随机命中原坏行继续 500；
- 坏行在后端长期残留（实测 >45 分钟仍在）。

触发必要条件：**存在 `isEdited=true` 的待生效编辑，并且该记录周期已结束**。
仅 `POST` 不 `PUT` 的限额过期后 `GET` 正常 `204`（阴性对照），所以不是「过期」本身，而是
「过期 + 待生效变更」这个状态组合未在读取路径处理。

## 1. 影响与边界（别向上夸大）

- **范围**：仅该玩家本人（`playerId` 由 Bearer 上下文固定），不跨玩家、不涉权限提升、不涉资金。
- **后果**：购买限额控制面（负责任博彩自服务功能）对该玩家不可用；无法读取/修改/删除自己的限额。
- **信息面**：500 body 只有 91 字节 JS TypeError message，不含堆栈、Prisma 原文、SQL、路径，
  **不构成信息泄露**（与本产品 operator 路由的 Prisma P2023 原文回显不是同一类问题）。
- **定级**：low（功能可用性缺陷 / 自 DoS + 持久脏数据）。
- **无自动化前置条件之外的成本**：需要玩家自己（或诱导玩家）完成 PUT 待生效编辑并等到周期结束。

## 2. 前置条件

1. **一个玩家会话（Bearer）**：生产玩家端开放自注册，免费、无需 KYC / 邮箱验证；
   `GET /player/account` 返回 200 且 `id` 为本人即身份自证。
2. **请求头**：`Site-Domain: play.<主域>`（该租户白名单前端域名）＋ 浏览器 UA。
3. **网络路径**：本机 `curl` 直连会被 ALB 统一 403，改
   `python3 requests(trust_env=False)` 或等价 HTTP/1.1 客户端直连；不要走平台代理。
4. 全程只用自建测试玩家，不碰真实玩家数据。

```python
import requests, time
S = requests.Session(); S.trust_env = False
H = {"Authorization": "Bearer <TOKEN>", "Site-Domain": "play.<主域>",
     "User-Agent": "<浏览器 UA>", "Content-Type": "application/json"}
B = "https://api.production.<产品域>"
r = lambda m, u, j=None: (S.request(m, B+u, headers=H, json=j, timeout=20) if j is not None
                          else S.request(m, B+u, headers=H, timeout=20))
```

## 3. 复现步骤（五步）

### 3.1 基线

```http
GET /player/purchase-limit
Authorization: Bearer <TOKEN>
Site-Domain: play.<主域>
```
`204 No Content`（无记录）。若已有记录先清到 204 或换一个新自建玩家。

### 3.2 建一条短周期限额（便于快速过期）

```http
POST /player/purchase-limit
{"durationInSeconds":5,"isRecurring":false,"limitAmount":10}
```
`200`：
```json
{"start":"...T16:30:08.151Z","end":"...T16:30:13.150Z","frequency":"Custom",
 "isRecurring":false,"durationInSeconds":5,"limitAmount":10,
 "isMarkedForRemoval":false,"isEdited":false}
```

### 3.3 提交待生效修改（关键一步）

```http
PUT /player/purchase-limit
{"durationInSeconds":300,"isRecurring":false,"limitAmount":50}
```
`200`：
```json
{..., "limitAmount":10, "isMarkedForRemoval":false, "isEdited":true}
```
判据：响应 **`isEdited` 由 false 变 true**，而 `start` / `end` / `limitAmount` 仍是旧值
——说明修改被存成「待生效」，原周期照常结束。

### 3.4 等待原周期结束 → 读取路径崩溃

超过第 3.2 步的 `end`（5 秒周期等 12 秒足够）后：

```http
GET /player/purchase-limit
Authorization: Bearer <TOKEN>
Site-Domain: play.<主域>
```
`500`，body 固定 91 字节：
```json
{"message":"Cannot read properties of null (reading 'toISOString')","code":"UNKNOWN_ERROR"}
```
连续 4 次均 500（不是瞬态抖动）。

### 3.5 坏行无法清除 → 自锁

```http
DELETE /player/purchase-limit
Content-Type: application/json

{}
```
`500`，同一 91 字节 body。改用 `{"reason":"x"}` 同样 500。
随后 `POST` 仍 `200`（可新建记录），但 `GET` 继续 500。

结论：状态写成后端脏行，公开 API 无任何路径能删除/修复它；该玩家的购买限额功能长期不可用。

## 4. 阴性对照（证明必要条件，别把「单纯过期」当漏洞）

另一个自建玩家只做：

```http
POST /player/purchase-limit
{"durationInSeconds":5,"isRecurring":false,"limitAmount":10}
```
**不做 PUT**，等过期后 `GET` ×4 → `204`（无 body），不崩。

差分结论：`isEdited=true` 的待生效编辑是必要条件；只过期不崩。

## 5. 判据速查

| 观察 | 含义 |
|---|---|
| POST 200 且回显 start/end | 写路由可用，记录已落库 |
| PUT 200 且 `isEdited:true`、start/end 未变 | 待生效编辑已写入（触发条件的一半） |
| 过期后 GET 500 / 91B `...reading 'toISOString'` | 崩溃成立（另一半条件满足） |
| 过期后 GET 204（对照账号） | 无 isEdited 编辑 → 不触发，作为阴性对照 |
| DELETE 500、POST 200 但 GET 仍 500 | 脏行不可清除，自锁成立 |

## 6. 失败排查

- **403 + 很短 body**：ALB/WAF 拦 UA 或出口 IP → 换浏览器 UA、换非 DC 出口、用 python requests 直连。
- **400 `{"message":"Malformed request"}`**：`Site-Domain` 不在白名单 → 用该租户前端域名。
- **401 `missing authorization header`**：Bearer 缺失/失效。
- **GET 一直 204**：没做过 PUT，或 PUT 未把 `isEdited` 置 true。
- **GET 时好时 500**：库内已存在坏行/多条记录，命中的是坏行；用全新自建玩家复现更干净。
- **等待后不崩**：等待时间不足 `endDate`（先用 `durationInSeconds:5` 缩短）；或 PUT 发生在原周期
  已结束之后（此时语义不同，重来一遍）。

## 7. 关联条目（同路由不同根因，别混）

- `rubyscion-prod-player-purchase-limit-massassign-lifecycle-no`（id=1078 / finding 531）：
  POST body 批量赋值生命周期字段（createdAt/isArchived/newLimit…）+ 金额/时长无值域校验。
  本条是其状态机副作用（isEdited 待生效编辑 + 过期）导致的**功能不可用**，根因与利用面不同。
- `rubyscion-prod-operator-prisma-uncaught-500-raw-echo`（id=872 / finding 356）：
  同路由的 Prisma 未捕获异常 500 原文回显（info-leak）。
  本条 500 只有 91B JS TypeError message，**不含** Prisma/SQL/堆栈，不属于该族。
- `rubyscion-staging-player-responsible-gambling-control-self-r`（id=1080 / finding 532）：
  负责任博彩控制面的自解除（staging），与本条的自锁方向相反。
