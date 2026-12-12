# schema-before-authz ≠ 鉴权绕过（Rubyscion/Scion）

## 结论
`FST_ERR_VALIDATION` 400 回吐字段只是信息泄露。补齐合法 body 后一律 `403 {"message":"Invalid permissions","code":"403"}`；权限来自 DB operator 记录，token claim 注入无效。

## 已实测失败的绕过变体（双环境，2026-11-08）
| 变体 | 结果 |
|---|---|
| 空 body / 逐级补字段（POST /platform-ops/site、/site-ops/provider） | 400 字段泄露 → 403 |
| staging 密钥 "staging" 伪造 HS256 token：userType=operator / isAdmin=true / permissions=[PLATFORM_ADMIN,SITE_WRITE] | 验签通过（进入业务层），operator 路由仍 403 |
| alg:none | 401 invalid authorization header |
| body 注入 userType/isAdmin/permissions | 403 |
| site-id 头（合法站点 UUID 1f21998c-6dbb-44c9-818a-1fd28ecc0125） | 403 |
| portal 查询参数（?portal=platform-ops） | 403 |
| 尾斜杠 /platform-ops/site/、PUT 同路径 | 404 Route not found |
| body 原型污染 {"__proto__":{"isAdmin":true}} | 400 FST_ERR_CTP_INVALID_JSON_BODY（secure-json-parse 拒绝） |

## 判据
- 拿到 400 `must have required property` → schema 前置成立（可记录为 low）；
- 补齐后 403 → 权限墙存在，**到此为止**，不要继续在同一路由上堆变体；
- 唯一潜在升级条件：拿到真实 operator 账号/其 DB 记录（如真实 operator userUUID + 可伪造 token 的弱密钥），此时泄露的 schema 可用于加速构造合法请求。

## 环境入口
- staging：Site-Domain `player-portal.staging.rubyscion.tech`，直连 --resolve 3.216.85.105；
- production：Site-Domain `play.peakplay.com`，直连 44.218.186.57 被 ALB 520B 403（我方出口被封），需经 122.246.4.30:17981 + --proxytunnel + --resolve；
- 玩家 Bearer 三步自助：GET /player/session/authconfig?userType=player → identitytoolkit accounts:signUp → /player/account/register(201) → /player/session/open(200)。
