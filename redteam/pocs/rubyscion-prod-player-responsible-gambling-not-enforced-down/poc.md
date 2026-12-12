# Rubyscion/Scion 生产玩家端「负责任博彩」控制可被玩家自行解除，且服务端在游戏启动处不强制执行

## 0. 一句话结论

任意自注册、未 KYC 的生产玩家 Bearer 可以单方面解除自己的负责任博彩（RG）控制，而且**解除与否服务端在关键下游根本不看**：

1. **Time Out 无「只能延长」约束**：生效中的 1 小时冷静期，一次 `POST` 就被按 `now + duration` 覆盖成 1 秒；
   `durationInSeconds` 传负数让 `end < start`（即时失效）；字符串 `"60"` 也被强转接受。前端文案称 "A Time Out cannot be ended early"。
2. **Self-Exclusion 可被自己撤销**：服务端自己在别处报错
   `"User can only mark self excluded status as PENDING"`，却放行 `{"selfExcludeStatus":"NONE"}`，
   把账号从 PENDING 立即改回 NONE。
3. **【核心 / 定 high 的依据】下游不强制执行**：冷静期生效中、或自排除 PENDING 状态下，
   `GET /player/games` 仍 200 返回全量游戏清单；`GET /player/games/evolution/launchURL` 仍签发
   `play_mode=real_money` 的真实游戏 URL（且该路由不需要 geolocation-token）。

→ 控制只存在于前端展示层，服务端既不校验也不拦截，属合规级（监管类控制）绕过。
影响限于玩家自身账号，无跨玩家越权。

> 与本产品 staging 同族条目（id 1080）的关系：time-out / self-exclude 两缺陷两环境一致；
> staging 的 **purchase-limit DELETE 硬删除在生产不复现**（见 §6），且 staging 条目没有
> 「下游不强制」这一段——本条目是生产环境的升级复现。

## 1. 前置条件

1. **一个生产玩家会话（Bearer）**：生产玩家门户开放邮箱自助注册，免费、无需 KYC / 邮箱验证。
   `GET /player/account` 返回 200 且 `id` 为本人，即身份自证。
2. **请求头**：`Site-Domain: play.<主域>`（生产门户域名，必须是租户白名单值，否则 404/403）
   ＋ 浏览器 UA。
3. **网络路径**：`python3 requests(trust_env=False)` 或等价 HTTP/1.1 客户端直连生产 API；
   走系统/平台代理会落到别的边缘，统一 403。
4. 全程只操作自建测试玩家，不碰真实玩家数据。

```python
import requests
S = requests.Session(); S.trust_env = False          # 禁系统代理
H = {"Authorization": "Bearer <TOKEN>",
     "Site-Domain": "play.<主域>",
     "User-Agent": "<浏览器 UA>",
     "Content-Type": "application/json"}
B = "https://api.production.<产品域>"
```

## 2. 基线

```http
GET /player/account HTTP/1.1
Authorization: Bearer <TOKEN>
Site-Domain: play.<主域>
```
`200 {"id":"<本人 playerId>","selfExcludeStatus":"NONE","isBanned":false,...}`
—— `id` 必须等于自己，同时记录 `selfExcludeStatus` 初值。

```http
GET /player/account/time-out HTTP/1.1
```
有无生效记录（无则 204/空），用于后续读回确认。

## 3. 判据一：Time Out 可缩短 / 可负数即时终止

### 3.1 建立基线：设 1 小时冷静期
```http
POST /player/account/time-out
{"durationInSeconds":3600}
```
`200 {"start":"2026-11-08T16:05:58.629Z","end":"2026-11-08T17:05:58.629Z","durationInSeconds":3600}`

### 3.2 主判据：激活中的 1h 被覆盖成 1s
```http
POST /player/account/time-out
{"durationInSeconds":1}
```
`200 {"start":"2026-11-08T16:02:52.160Z","end":"2026-11-08T16:02:53.160Z","durationInSeconds":1}`

判据：`end` 从 17:05 被改到 16:02:53 —— 服务端按 `now + duration` **重写**记录，
而不是取 `max(原 end, now+duration)`。

### 3.3 更强形态：负值使 end 早于 start
```http
POST /player/account/time-out
{"durationInSeconds":-3600}
```
`200 {"start":"2026-11-08T16:02:55.176Z","end":"2026-11-08T15:02:55.176Z","durationInSeconds":-3600}`

判据：`end < start`，冷静期语义上即时失效；服务端无正整数/范围校验。

### 3.4 类型强转
```http
POST /player/account/time-out
{"durationInSeconds":"60"}
```
`200` —— 字符串被强转照常计算，说明 body 走宽松转换层而非严格 schema。

## 4. 判据二：Self-Exclusion 可单方面改回 NONE

```http
PUT /player/account/self-exclude
{"selfExcludeStatus":"PENDING"}
```
`200 {"id":"<playerId>","selfExcludeStatus":"PENDING","isBanned":false}`

```http
PUT /player/account/self-exclude
{"selfExcludeStatus":"NONE"}
```
`200 {"selfExcludeStatus":"NONE",...}` —— 立即撤销。

**阴性对照（自证服务端本意）**：
```http
PUT /player/account/self-exclude
{"selfExcludeStatus":"COMPLETED"}
```
`500 {"message":"User can only mark self excluded status as PENDING","code":"UNKNOWN_ERROR"}`

即服务端自己认为「玩家只能标记为 PENDING」，但 allowlist 只拦了 COMPLETED，
把 NONE 当合法值放行 —— 自我排除（RG 中最不可逆的一项）变成可随时反悔。

## 5. 核心判据三：服务端下游不强制执行

先确保 RG 状态**确实生效**：
```http
POST /player/account/time-out
{"durationInSeconds":3600}
```
`200 {"start":"2026-11-08T16:06:46.044Z","end":"2026-11-08T17:06:46.044Z"}`
（并 `GET /player/account/time-out` 读回确认）

### 5.1 冷静期生效中仍返回全量游戏清单
```http
GET /player/games HTTP/1.1
Authorization: Bearer <TOKEN>
Site-Domain: play.<主域>
geolocation-token: <目标国 ALLOWED JWT>
```
`200 {"games":[...]}` —— 实测 1234 条（relax 817 / evolution 417），未做任何 RG 拦截。

### 5.2 冷静期生效中仍签发 real_money 启动 URL（连地理令牌都不需要）
```http
GET /player/games/evolution/launchURL?gameCode=<UUID>&currencyCode=GOLD_COINS HTTP/1.1
Authorization: Bearer <TOKEN>
Site-Domain: play.<主域>
```
`200 {"gameUrl":"https://<provider>.evo-games.com/entry?params=..."}`

把 `params` 做 base64 解码可见：
```
play_mode=real_money
casino_id=<品牌 casino id>
table_id=<table id>
```
**且不带 `geolocation-token` 同样 200** —— 该路由的地理 + RG 双重前置都没做。

### 5.3 自排除 PENDING 状态下同样不拦
`PUT /player/account/self-exclude {"selfExcludeStatus":"PENDING"}` → 200 之后，
重复 5.1 / 5.2 → 仍 `200` / 仍 `play_mode=real_money`。

判据：**只要 RG 状态生效中仍能拿到 `play_mode=real_money` 的启动 URL，就判定服务端未执行 RG**，
与前端文案无关。

## 6. 生产 vs staging 差异（阴性对照，别照搬）

| 子缺陷 | staging（id 1080） | 生产（本条） |
|---|---|---|
| time-out 缩短 / 负值 | 复现 | **复现（A/B 双账号）** |
| self-exclude 撤销回 NONE | 复现 | **复现（含 500 自我对照）** |
| 下游不强制（game list / launchURL real_money） | 未测 | **复现，且 launchURL 免地理令牌** |
| purchase-limit DELETE 硬删除 | 复现（记录当场消失） | **不复现** |

生产 `DELETE /player/purchase-limit`（`Content-Type: application/json`，body `{}`）：
- 非循环限额 → `200` 返回同一记录 `isMarkedForRemoval:false`，随后 `GET` 记录仍在（no-op，**未硬删除**）；
- `isRecurring:true` 限额 → `200 isMarkedForRemoval:true`（期末移除，**符合正常语义**）。

同理 `POST /player/purchase-limit` 在生产仍可 `limitAmount=-500` / `durationInSeconds=-1` /
`createdAt` 覆盖 `start` → 200 落库（详见关联条目 id 1078），但这是独立缺陷，不并入本条定级。

## 7. 阴性/边界（不要重复投入）

| 尝试 | 结果 | 结论 |
|---|---|---|
| `POST /player/purchase/intent`、`/player/redemptions/intent` 在 NONE / 冷静期 / 自排除 PENDING 三态 | 均先 `401` sumsub KYC challenge（action=purchase/redemption） | KYC 门先于 RG 判定，出入金链路未被本缺陷影响 |
| 实际打开签发出的 `real_money` gameUrl | 落到 GeoComply "Validate location" 页 | 地理合规在外层提供商侧仍有拦；未完成实际游玩，不宣称可真实下注 |
| 无 Authorization | `401 {"message":"missing authorization header"}` | 鉴权先于业务逻辑，不属于免鉴权面 |
| time-out 注入 `playerId`/`start`/`end` | 服务端按 `now+duration` 重生成 | 无跨玩家、无时间伪造 |

**影响上限**：全部作用于玩家自己的账号，无跨玩家越权；危害是监管类 RG 控制失效
（多数司法辖区中 time-out / self-exclusion 为法定控制项），并可延伸到「玩家被诱导后自行解除冷静期再继续投注」。

## 8. 失败排查

- **403 / 400 `{"message":"Malformed request"}`**：`Site-Domain` 不在生产租户白名单 →
  先 `GET /player/config` 做 200/400 基线，换生产门户域名。
- **401 `missing authorization header`**：Bearer 缺失/过期，重新注册或重开 session。
- **全路由 404**：落到别的 vhost/边缘 → 改直连、禁系统代理。
- **time-out 回显 start/end 未变**：该部署已加「只能延长」校验 → 仍以判据 3 为主。
- **launchURL 报地理错误**：该环境要求 xpoint `geolocation-token`，可用 xpoint LITE 伪造目标国坐标换取
  （本环境 Evolution 路由不需要）。
- **`GET /player/games` 200 但 launchURL 4xx**：区分「清单未拦」与「启动未拦」，后者才是核心判据。

## 9. 关联

- 同族 staging 三缺陷（medium，含硬删除）：`rubyscion-staging-player-responsible-gambling-control-self-r`（id 1080）。
- 同一后端的 `POST /player/purchase-limit` 批量赋值 / 无范围校验（生产）：`rubyscion-prod-player-purchase-limit-massassign-lifecycle-no`（id 1078）。
- 生产玩家 Bearer 获取（Firebase 自助注册 → `/player/session/open`）与 Site-Domain 判据：`rubyscion-staging-operator-write-routes-schema-before-authz`（id 862）。
