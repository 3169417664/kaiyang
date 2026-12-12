# 生产+staging：5 条 operator 写路由 schema 校验先于权限判定（逐字段回吐必填链与枚举）

## 一句话
Fastify 路由的 body/params JSON-schema 校验排在 authentication 之后、operator 授权之前。任意自注册低权限玩家 Bearer + 空/畸形 body，即可让 operator 写路由逐字段回吐必填链与枚举常量；补齐合法 body 后生产与 staging 一律 `403 Invalid permissions` —— 只有信息泄露，没有写入、没有绕过权限墙。

## 缺陷族定位（先看已有条目，别重复手搓）
- kb 862：staging operator 写路由的第一轮枚举（accounts/permissions/tags/ban/games/purchase-packs 的字段名 + 完整取 token 流程）。
- kb 1074：生产 `balance/update` 的深挖，含 `site-id` 头在鉴权前直送 Prisma 的 P2023/400/403 三态 site oracle。
- kb 1004（negative）：schema-先于-鉴权不能升级为鉴权绕过，claim 注入/alg:none/原型污染/路径变体全灭。
- **本条增量**：生产侧的 ban / tags / permissions / games 四条写路由同族复现 + 完整 schema 尾链（games 的 config→category）+ 枚举常量规模（currencyCode 5、tag 8、role 7）+ 明确「playerId 无 uuid 校验、无 IDOR / 无存在性 oracle」这一负向结论。

## 前置（三件）
1. 任意可自助注册的玩家账号，换到玩家 `sessionToken`（流程同 kb 862 步骤 1–3）：
   `GET /player/session/authconfig?userType=player` 取 Firebase web apiKey → identitytoolkit `accounts:signUp` → `POST /player/account/register`（201）→ `POST /player/session/open`（200, sessionToken）。
2. 环境白名单头：
   - 生产：`Site-Domain: play.peakplay.com`
   - staging：`Site-Domain: player-portal.staging.rubyscion.tech`
   错值落到别的 vhost（404/403），先做基线再判定。
3. 不需要任何 operator 权限或凭据。全程 `curl --noproxy '*'` 直连、浏览器 UA、间隔 ≥1s。

## 0) 基线对照（必做）
```bash
curl -s --noproxy '*' -A "$UA" -H "Site-Domain: $SD" \
  -H "Authorization: Bearer $TOKEN" "$API/player/account"
# 期望 200 {"id":"<userUUID>","name":"..."}
```
不 200 就别继续：后面的 400/403 无法归因到「schema 先于鉴权」。

## 1) 鉴权三元组顺序（核心判据）
| 请求 | 响应 | 结论 |
|---|---|---|
| 无 Authorization + 完整 body | `401 missing authorization header` | authentication 在最前，schema 不向匿名泄露 |
| Bearer + 空 body | `400 {"code":"FST_ERR_VALIDATION","message":"body must have required property '<字段>'"}` | schema 先于 authorization |
| Bearer + 完整合法 body | `403 {"message":"Invalid permissions","code":"403"}` | 权限墙存在，仅 schema 泄露 |

## 2) 5 条路由与必填链（逐字段补齐法）
| # | 路由 | 空 body 报错链 |
|---|---|---|
| 1 | `POST /player-ops/players/{playerId}/balance/update` | `currencyCode` → `amount` → `playthroughRate` |
| 2 | `POST /player-ops/players/{accountId}/ban` | `isBanned` |
| 3 | `POST /player-ops/players/{accountId}/tags` | `tag` |
| 4 | `POST /iam-ops/accounts/{accountId}/permissions` | `permissions` → 元素内 `subject`、`role` |
| 5 | `POST /site-ops/games` | `name` → `provider` → `gameTile` → `isActive` → `config` → `category` |

请求模板：
```bash
curl -s -i --noproxy '*' -A "$UA" \
  -H "Site-Domain: $SD" \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -X POST "$API/player-ops/players/$UID/balance/update" -d '{}'
```
每轮按报错补一个字段，直到 403 收尾。

## 3) 枚举常量怎么取（不要猜值）
给某字段一个非法值，Fastify 会把所有合法成员逐个列出：
```
400 {"message":"body/currencyCode must be equal to constant, body/currencyCode must be equal to constant, ...(×5), body/currencyCode must match a schema in anyOf"}
```
- 重复次数 N = 枚举成员数（currencyCode 实测 N=5）。
- 再对候选值单发做差分：**400 = 不通过 schema（非成员）；403 = 通过 schema 落到权限墙（成员）**。
- 实测成员：`currencyCode` 的 `GOLD_COINS`、`WON_EMERALDS` 均 403（有效）；`X` → 400 ×5。
- `tag` 为 8 个常量、`permissions[].role` 为 7 个常量（本轮只确认数量，未逐个取回值；补测用上面的 N + 400/403 差分即可枚举，注意单发节流）。

## 4) 参数 schema 差异
- `ban` 的 `params/accountId` 有 format 校验：`/player-ops/players/abc/ban` → `400 params/accountId must match format "uuid"`。
- `balance/update` 的 `{playerId}` **不做 uuid 校验**：不存在 UUID、他人 UUID、非 uuid 字符串最终都是同一个 403（鉴权前不查玩家表）——无 IDOR、无存在性 oracle。这与 kb 1074 中 `site-id` 头造成的三态 oracle 是两回事，别混。

## 5) 边界（必须同时记录，防止误升级）
- 权限墙未被绕过：生产与 staging 补齐合法 body 均 403 `Invalid permissions`。
- 无写入：探测前后 `GET /player/balance` 数值不变；无封禁/标签/权限变更。
- 定级：info-leak / authorization ordering，severity low。
- 价值：泄露的是打金写原语（含 `WON_EMERALDS`）与 operator 权限模型结构，等于拿到这些接口的半份请求 schema，可用于后续精确构造 IDOR / 参数污染 / 权限边界测试。

## 6) 常见失败原因
- 400 是 `Unexpected token` / `Invalid JSON` 而不是 `required property` ⇒ Content-Type 不是 `application/json`，或 body 传了空字符串。
- 404 ⇒ Site-Domain 用了对方环境的域名，或该路由在目标 build 中不存在。
- 直接 401 ⇒ 漏 `Authorization`，或 sessionToken 过期 / 环境不匹配。
- 出现 200/201 ⇒ 说明真的有 operator 权限，那是另一个漏洞，不要记成本条。

## 7) 原文出处
task#36 finding_id=529（prod userUUID `01f69781-04cc-4a0a-9a15-1586eefcd04b`；staging userUUID `a9b3c2ff…`）；原始回显落盘 `data/tasks/36/i17396/probe~probe5.log`、`data/tasks/36/i17453/confirm2.log`（2026-11-08 23:30 CST 复核）。
