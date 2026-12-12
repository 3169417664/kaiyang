# 生产 /player-ops：站点特性开关与 site-id→Prisma 均先于 operator 权限判定

## 结论先行

生产后端 `player-ops` 命名空间的实际判定顺序：

```
authentication  →  site 特性开关 / site-id 查 Prisma  →  operator 权限判定
```

因此任意**自注册零权限玩家 Bearer** 可在权限墙之前观察到两类信息：

| # | 观察点 | 表现 | 含义 |
|---|---|---|---|
| A | `GET /player-ops/players/{id}/purchase-limit`、`/time-out`、`/self-exclusion` | `400 {"message":"This feature is not enabled","code":"FEATURE_DISABLED"}` | 特性开关先短路，零权限账号可读该站点特性是否开启 |
| A' | `GET /player-ops/bonus` | `403 {"code":"BONUS_DISABLED","message":"Bonus is disabled"}` | 同一顺序缺陷的 bonus 变体 |
| — | `GET /player-ops/players/{id}`、`/players/{id}/bets`、`/players/{id}/purchases`、`/balance` | `403 {"message":"Invalid permissions","code":"403"}` | 同前缀普通路由，证明返回 400 不是因为路由不存在 |
| B | 上述 players/redemptions 路由 + 请求头 `site-id` | 非法值 500 `P2023` 原文；随机合法 UUID 400 `INVALID_SITE`；真实 siteId 403 | site-id 在权限判定前直入 `prisma.siteConfig.findUnique()`，构成站点存在性三态 oracle |

**边界（必须写进报告）**：权限墙未被绕过，未读取任何注单/采购/operator 数据；oracle 只对已知候选 UUID 有效，UUID 随机不可枚举。severity=low，归类 improper-authorization-ordering / info-leak。

> 说明：B 部分（site-id → Prisma 三态 oracle）在本产品上已有系统性记录（kb 1007 recheck/platform-ops 路由、kb 1077 staging `/player-ops/bonus` GET）。本条的新增价值是 **A：生产环境三条「负责任博彩」特性路由的 feature gate 先于 operator 权限判定**，以及 B 在 `/players/{id}/bets`、`/players/{id}/purchases`、`/redemptions/players/{id}`、`/players` 这组路由上的生产实例。

## 一、前置条件

1. 一个**自注册的低权限玩家**账号（不要用真实玩家号）。生产玩家 Firebase 项目开放 email/password 自助注册：
   - `GET /player/session/authconfig?userType=player` → 取 web apiKey，确认 `enabledProviders` 含 `email`
   - `POST https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=<apiKey>` → idToken
   - `POST /player/account/register` → 建号
   - `POST /player/session/open` → `sessionToken`（**使用它，不是 idToken**）
2. 请求头 `Site-Domain: play.<主域>`（该环境白名单值；换值会落到别的 vhost → 404/403）。
3. 网络：**直连**。`python3 urllib` 用 `ProxyHandler({})`，`requests` 用 `trust_env=False`，或 `curl --noproxy '*'`。经平台 mitm 代理访问生产会 403。
4. 浏览器 UA；只用自己的 playerId 做参数。

## 二、复现命令

```bash
API='https://api.production.<后端域>'
SD='play.<主域>'
UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
TOK='<自建玩家 sessionToken>'
SELF='<本人 playerId>'
H=(-s -i --noproxy '*' -A "$UA" -H "Site-Domain: $SD")
AU=(-H "Authorization: Bearer $TOK")

# 0) 对照：token 与站点头有效
curl "${H[@]}" "${AU[@]}" "$API/player/account"
# → 200 {"id":"<SELF>","name":"..."}

# ---- A. 特性开关先于 operator 权限判定 ----

# A1 特性关闭的站点：feature gate 先短路（同前缀普通路由为 403）
curl "${H[@]}" "${AU[@]}" "$API/player-ops/players/$SELF/purchase-limit"
# → 400 {"message":"This feature is not enabled","code":"FEATURE_DISABLED"}
curl "${H[@]}" "${AU[@]}" "$API/player-ops/players/$SELF/time-out"
curl "${H[@]}" "${AU[@]}" "$API/player-ops/players/$SELF/self-exclusion"
# → 同构 400 FEATURE_DISABLED

curl "${H[@]}" "${AU[@]}" "$API/player-ops/bonus"
# → 403 {"code":"BONUS_DISABLED","message":"Bonus is disabled"}

# A2 对照：同前缀但不是 feature-gated 的路由 → 统一 403
curl "${H[@]}" "${AU[@]}" "$API/player-ops/players/$SELF"
curl "${H[@]}" "${AU[@]}" "$API/player-ops/players/$SELF/bets"
curl "${H[@]}" "${AU[@]}" "$API/player-ops/players/$SELF/purchases"
# → 403 {"message":"Invalid permissions","code":"403"}

# 判据：同一 Bearer 下 400 FEATURE_DISABLED ≠ 403 Invalid permissions，
#       证明 feature 判定先于 operator 权限判定；返回码随站点特性开关变化。
#       若目标站点已开启该特性，同一请求会变成 403 Invalid permissions —— 这就是状态位。

# ---- B. site-id 头先于权限进入 Prisma（生产 players 路由实例） ----

P="$API/player-ops/players/$SELF/bets"
curl "${H[@]}" "${AU[@]}" -H 'site-id: abc' "$P"
# → 500 {"message":"\nInvalid `prisma.siteConfig.findUnique()` invocation:...
#         Error creating UUID, invalid length: expected length 32 for simple format, found 3",
#         "code":"P2023"}
curl "${H[@]}" "${AU[@]}" -H 'site-id: 11111111-2222-4333-8444-555555555555' "$P"
# → 400 {"message":"That site does not exist","code":"INVALID_SITE"}
curl "${H[@]}" "${AU[@]}" -H 'site-id: 1f21998c-6dbb-44c9-818a-1fd28ecc0125' "$P"
# → 403 {"message":"Invalid permissions","code":"403"}

# 同三态在以下路由复现：
#   GET /player-ops/players
#   GET /player-ops/players/{id}/purchases
#   GET /player-ops/redemptions/players/{id}

# 顺序证明：无 Authorization 时更早失败
curl "${H[@]}" -H 'site-id: abc' "$P"
# → 401 {"message":"missing authorization header","code":"401"}
```

## 三、判据表

| 观察 | 结论 |
|---|---|
| 无 Authorization → 401 `missing authorization header` | 鉴权在最前，端点受保护 |
| 有 Bearer + `purchase-limit`/`time-out`/`self-exclusion` → 400 `FEATURE_DISABLED` | **feature 判定先于 operator 权限成立**（信息泄露：站点特性状态可枚举） |
| 有 Bearer + `/bonus` → 403 `BONUS_DISABLED` | 同顺序缺陷的 bonus 变体 |
| 有 Bearer + `/players/{id}`、`/bets`、`/purchases`、`/balance` → 403 `Invalid permissions` | 对照，排除"路由不存在/统一拒绝" |
| `site-id` 非 UUID → 500 `P2023` 含 `prisma.siteConfig.findUnique()` | header 先于 authz 进 ORM 成立 |
| 随机合法 UUID → 400 `INVALID_SITE`；真实 siteId → 403 | 站点存在性三态 oracle 成立 |
| 补齐合法 site-id 后恒 403 | 上限为信息泄露，不可升级 |
| 404 / 短 403（awselb） | Site-Domain 用错，或 UA/出口被 ALB 拦 |
| 400 `Malformed request` | `Site-Domain` 不在白名单 |

## 四、失败常见原因（按出现顺序）

1. **走了代理**：经平台 mitm 代理访问生产 operator 面会 403；必须直连（`ProxyHandler({})` / `trust_env=False` / `--noproxy '*'`）。
2. **Site-Domain 用错**：必须是该租户的前端域名（如 `play.<主域>`），否则落到别的 vhost → 404/403。
3. **Firebase 未开放自助注册**：`OPERATION_NOT_ALLOWED` = 该项目禁 signUp；必须用**玩家**项目。
4. **Authorization 用了 idToken 而非 sessionToken**：只有 `/player/session/open` 换出的 `sessionToken` 被 operator 路由识别。
5. **把 400 FEATURE_DISABLED 当成"路由不存在"**：要以同前缀 `/players/{id}` 的 403 Invalid permissions 作对照；且特性开启时该路由会返回 403，状态变化本身即判据。
6. **直接传合法 siteId**：只会看到 403，容易误判"没命中"；要先用 `abc` 拿 500、再用不存在 UUID 拿 400。

## 五、价值与边界

- 可收集：某站点 feature 开关状态（purchase-limit / time-out / self-exclusion / bonus）、Prisma 模型与调用名、UUID 解析内部细节、真实 siteId 存在性。
- 不可做：绕过 403 权限墙、读取注单/采购/operator 数据、切换租户。UUID 随机不可枚举。
- 关联：kb 1007（recheck / platform-ops 路由三态 oracle）、kb 1077（staging `/player-ops/bonus` GET site-id oracle）、kb 1074（`balance/update` site-id + body schema）、kb 862（operator 写路由 body schema 先于鉴权）。
- 同族负面情报（不要再重复试）：kb 1009（伪造 operator 声明 / XFF / X-Operator 等头全灭）、kb 1079。
