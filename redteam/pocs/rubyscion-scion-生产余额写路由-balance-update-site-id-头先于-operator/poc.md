# balance/update：可选前置泄露与写窗口判定

## 一句话
生产 `POST /player-ops/players/{playerId}/balance/update`（打金命门）沿用 schema-先于-鉴权缺陷族：`site-id` 头在 operator 权限检查前进 Prisma（P2023 500 / 400 INVALID_SITE / 403 三态 site oracle），body schema 逐字段回吐；但**无任何写先于鉴权、无越权写窗口**。

## 前置
自注册生产玩家 Bearer + `Site-Domain: play.peakplay.com`，直连（`--noproxy '*'`，UD=$ARTEX_UA）。

## 判据（2026-11-08 实测）
| 请求 | 响应 |
|---|---|
| 无 Authorization + 完整 body | 401 missing authorization header |
| Bearer + `{"currencyCode":"GOLD_COINS","amount":0,"playthroughRate":0}` | 403 Invalid permissions |
| 同上 + 头 `site-id: abc` | 500 `{"code":"P2023","message":"Invalid `prisma.siteConfig.findUnique()` invocation ... found 3"}` |
| 同上 + 头 `site-id: <随机合法UUID>` | 400 `INVALID_SITE` |
| 同上 + 头 `site-id: <真实siteId>` | 403 Invalid permissions |
| 空 body / 只给 currencyCode / 再给 amount | 400 required currencyCode → amount → playthroughRate |
| `__proto__`(顶层/首位/嵌 amount/嵌 player)、`constructor.prototype` | 400 `FST_ERR_CTP_INVALID_JSON_BODY`（secure-json-parse 拒） |
| alg=none / HS256("staging") 伪造 operator 声明 | 401 invalid authorization header |
| 合法 Bearer + X-User-Type/X-Role/X-Permissions/Operator 头 | 403 |
| 路径 abc / 不存在 UUID / body/query playerId 污染 | 全部 403 且逐字节相同（鉴权前不查玩家表，无 IDOR/存在性 oracle） |

## 枚举情报
- currencyCode 5 常量中确认 4 个成员：GOLD_COINS、WON_EMERALDS、IN_PLAY_EMERALDS、WITHDRAWN_EMERALDS（400=非成员，403=成员）。
- amount=-1、amount="1"、playthroughRate=-1 均通过 schema（无 minimum/严格数值约束）——若未来拿到 operator 账号，可直接用负数改账。

## 边界
权限墙未绕过（合法值恒 403），探测前后 `GET /player/balance` 恒 {GOLD_COINS:20000, 其余 0}；仅信息泄露，不可升级为改账。

## 同族
kb 1007（recheck/site 路由的 site-id oracle）、kb 1004（schema-先于-鉴权不能绕过权限墙，negative）。