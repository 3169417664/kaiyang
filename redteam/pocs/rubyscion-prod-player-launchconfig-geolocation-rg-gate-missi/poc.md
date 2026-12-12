# Rubyscion/Scion 玩家端 POST /player/games/<provider>/launchconfig：地理门与负责任博彩门双缺失

## 0. 一句话结论

同一玩家 Bearer、同一时间段内：

- 站点**已开启** xpoint 地理围栏并强制——`GET /player/games`、`GET /player/geolocation/check` 均返回
  `401 {"code":"challenge","challenge":{"type":"geolocation","provider":{"code":"xpoint",...}}}`；
- 但 `POST /player/games/<provider>/launchconfig`（实例 provider = `lootwinner`，落到 rubygames 后端）
  **既不看 geolocation-token，也不看 RG 状态**，直接 `200` 返回
  `currency=SWEEP_TICKETS`（真钱 SC）的签名启动 URL；
- Time Out 冷静期生效中、Self-Exclusion=`PENDING` 状态下，同路由仍照常签发。

即：不是伪造地理令牌绕过围栏，而是**这条启动路由上地理门与 RG 门整门缺失**。staging 同构。

## 1. 前置条件

1. **一个目标玩家会话（Bearer）**：门户开放邮箱自助注册，免费、无需 KYC/邮箱验证。
   `GET /player/account` 返回 200 且 `id` 为本人，即身份自证。
2. **请求头**：
   - `Site-Domain: play.<主域>` —— 必须是该环境租户白名单值，错值落别的 vhost → 404/403；
   - `Authorization: Bearer <sessionToken>`；
   - 浏览器 UA。
3. **网络路径**：`python3 requests(trust_env=False)` 或 `curl --noproxy '*'` 直连；
   走系统/平台代理会落到别的边缘，统一 403。
4. 全程只操作自建测试玩家，不碰真实玩家数据。

```python
import requests
S = requests.Session(); S.trust_env = False      # 禁系统代理
H = {"Authorization": "Bearer <TOKEN>",
     "Site-Domain": "play.<主域>",
     "User-Agent": "<浏览器 UA>",
     "Content-Type": "application/json"}
B = "https://api.production.<产品域>"
```

## 2. 四发判据（同会话、同 Bearer）

### 2.1 对照：先证明地理门确实开着且强制

```http
GET /player/games HTTP/1.1
Site-Domain: play.<主域>
Authorization: Bearer <TOKEN>
```
`401 176B`
```json
{"message":"Challenge must be completed to continue","code":"challenge",
 "challenge":{"type":"geolocation","provider":{"code":"xpoint",
 "config":{"clientKey":"<品牌>5937prod"}}}}
```

```http
GET /player/geolocation/check HTTP/1.1
（同上头）
```
`401` 同一 challenge。

判据：两条独立路由都 401 geolocation challenge ⇒ feature 开启且服务端对**这个玩家**强制，
不是「feature 没开」。

### 2.2 主判据：launchconfig 不带地理令牌也签发真钱令牌

```http
POST /player/games/lootwinner/launchconfig HTTP/1.1
Site-Domain: play.<主域>
Authorization: Bearer <TOKEN>
Content-Type: application/json

{"gameId":"aces-high","currency":"SWEEPS_COINS"}
```
`200 405B`
```json
{"gameUrl":"https://aces-high.production.rubygames.tech/launcher.html
 ?currency=SWEEP_TICKETS&deployment=scion-<部署>&platformCode=<品牌>
 &orientation=landscape#token=<REDACTED>"}
```

令牌 payload（base64 段可解）：
```
{"currency":"SC","gameCode":"aces-high","uid":"<本人 playerId>","iat":...}
```

对照：`currency` 传 `GOLD_COINS` → `200`，回显 `currency=POINTS`，令牌 `currency="GC"` —— 同一 uid，
说明映射关系是「SWEEPS_COINS → SWEEP_TICKETS/SC（真钱）」「GOLD_COINS → POINTS/GC（免费币）」。

**判据**：同会话下 `/player/games` 被 401 拦、launchconfig 却 200 且令牌 `currency=SC`，
即该路由缺失地理校验。

### 2.3 RG 冷静期不拦

```http
POST /player/account/time-out
{"durationInSeconds":120}
```
`200 {"start":"...","end":"...","durationInSeconds":120}`

重复 §2.2 → 仍 `200` 且 `currency=SWEEP_TICKETS`。

### 2.4 Self-Exclusion=PENDING 不拦

```http
PUT /player/account/self-exclude
{"selfExcludeStatus":"PENDING"}
```
`200 {"selfExcludeStatus":"PENDING",...}`

重复 §2.2 → 仍 `200` 且 `currency=SWEEP_TICKETS`。

### 2.5 staging 同构

`HOST=https://api.staging.<产品域>`、`Site-Domain: player-portal.staging.<产品域>`，
同一 body（`gameId=aces-high`、`currency=SWEEPS_COINS`），无 geolocation-token，
在冷静期 / 自排除 PENDING 中同样 `200` 返回同构 gameUrl。

## 3. 判据汇总

1. 必须先拿到 §2.1 的 `401 challenge` 对照，否则单独的 200 无法归因（可能只是 feature 未开）。
2. 核心差分：**同一 Bearer、同一时段** `/player/games` 401 vs `launchconfig` 200。
3. 真钱判定看令牌 payload 的 `currency`：`SC`/`SWEEP_TICKETS` 成立；`GC`/`POINTS` 不算。
4. RG 判定必须先把状态落库并读回确认（time-out 的 start/end、self-exclude 的状态字符串），
   再看同状态下是否仍签发。

## 4. 边界与影响

- 仅作用于玩家自己的账号，无跨玩家越权；属监管类控制（地理围栏 / 冷静期 / 自我排除）失效。
- 本次未实际开局、未消耗余额、未触碰真实玩家，**不宣称可真实下注**；外层游戏提供商侧可能另设
  GeoComply 校验（同族 id 1082 的观察）。
- 单条路由的服务端控制缺失，按业务逻辑/合规绕过定级 medium。

## 5. 常见失败原因

| 现象 | 原因 / 处理 |
|---|---|
| `403` 或 `400 {"message":"Malformed request"}` | `Site-Domain` 不在租户白名单；先 `GET /player/config` 做 200/400 基线，换门户域名 |
| `401 missing authorization header` | Bearer 缺失/过期；重新注册或 `/player/session/open` |
| 全路由 `404` | 落到别的 vhost/边缘；改直连并禁系统代理 |
| launchconfig 返回 geolocation 错误/4xx | 该部署已把地理门补到这条路由（修复态）；换 provider slug 复核 |
| `200` 但回显 `currency=POINTS` | 拿到的是 GC 免费币，不是真钱，本条不成立 |
| `currency` 值报非法 | 该品牌未映射该币种，换 `GOLD_COINS` 做对照先行确认路由存在 |

## 6. 关联

- 同后端 RG 控制可被玩家自行解除、且下游不强制（evolution `/player/games/<game>/launchURL` 实例，high）：
  `rubyscion-prod-player-responsible-gambling-not-enforced-down`（id 1082）。
- 地理围栏的另一种绕过机制（伪造 xpoint LITE GPS 换 ALLOWED 令牌）：
  `rubyscion-xpoint-geolocation-token-forged-us-gps-not-ip-boun`（id 1040）。
- 玩家 Bearer 自助注册链与 Site-Domain 判据：
  `rubyscion-staging-operator-write-routes-schema-before-authz`（id 862）。
