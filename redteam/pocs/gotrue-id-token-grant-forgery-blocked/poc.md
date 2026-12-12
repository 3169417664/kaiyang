# GoTrue id_token 外部身份断言：伪造面已被标准验签封死（阴性结论）

## 结论
对 Supabase GoTrue 的 `POST /auth/v1/token?grant_type=id_token`，**不要**把「alg=none / 算法混淆 / 自签 RSA / JWK 注入能过」当作默认假设。现代 GoTrue 会强制校验外部 provider 的签名与 iss/aud 白名单，20+ 形态全部 `400 {"error":"invalid request","error_description":"Bad ID token"}`。

## 实测（2026-11-10，ref=gmnlzlvbrzdymemmmjpy，前端 anon JWT 作 apikey）
全部 400 Bad ID token、无一签发 access_token：
- alg=none / None / NONE + 完整 Google claims（iss=https://accounts.google.com、aud=真实 client_id、email=admin@…、email_verified=true、exp+3600）
- HS256 密钥 = anon JWT 原文 / project ref / 空串 / Supabase 官方 super-secret
- RS256 真实 2048 位自签（iss/aud 均正确）
- RS256→HS256 算法混淆 12 变体（Google 公开 JWKS 还原的 PEM / 去换行 PEM / n 的 b64 / x5c × HS256/384/512）
- jwk / jku / x5u 头注入、kid 路径穿越、ES256/PS256、typ=at+jwt、crit、5 段、2 段无签名、8KB、中文段
- 跨令牌混淆：本站真实 authenticated access_token 或 anon JWT 当 id_token
稳定性：同 payload 连打 3 次响应 md5 恒定。

## 可直接复用的判据（省时间）
| 观察 | 含义 |
|---|---|
| `{}` / 无 provider → `id_token required` | 端点存在 |
| `{"id_token":"garbage"}` → `provider or client_id and issuer required` | 端点存在 |
| provider=google + garbage → `Bad ID token` | 进入真实验签（不是 provider 未启用） |
| provider=apple/azure + garbage → `Unable to detect issuer in ID token for X provider` | 该分支先解 issuer |
| provider=facebook/keycloak → `provider_disabled ... issuer "..."` | 该 provider 未启用 |
| provider=github/gitlab/... → `Custom OIDC provider "X" not allowed` | 非内置 provider 名 |
| 自定义 `client_id`+`issuer`，issuer 非三家 → `API request is blocked. Only Apple, Google or Firebase issuer allowed.` | issuer 白名单精确匹配（大写/尾斜杠/子域/`@`/子路径全部拒绝） |
| `id_token:123` → `bad_json ... IdTokenGrantParams.id_token of type string` | GoTrue 实现指纹，无 500 |

## 零凭据可读的配置指纹（顺带）
`GET /auth/v1/settings` + 仅 anon JWT → 200，回显全部 external provider 开关、`mailer_autoconfirm`、`saml_enabled`、`saml_private_key_next_configured`、`passkeys_enabled`。可用它一眼判断「本项目到底启用了哪个外部 provider」，避免盲打。
`GET /auth/v1/authorize?provider=google` → 302 到 accounts.google.com，直接泄露真实 OAuth client_id 与固定 redirect_uri。

## 相关面同批判死
- `/.well-known/oauth-authorization-server` → 404 `requested path is invalid`；`/auth/v1/.well-known/oauth-authorization-server`、`/auth/v1/oauth/register|authorize|token|authorizations/{id}/consent` → 404 `feature_disabled "OAuth server is disabled"` ⇒ **kb#1152 的 refresh_token 无限滚动链路在此类项目不可用**。
- `/auth/v1/sso/saml`、`/metadata`、`/acs` → 404 `saml_provider_disabled`（即使 settings 里 `saml_private_key_next_configured=true` 也只是密钥预置）。

## redirect_to 白名单（GoTrue 侧，实测严格）
`authorize` 阶段 `redirect_to` 原样透传，但 `/auth/v1/callback` 按白名单裁决：仅 `https://<站点域>` 前缀（含任意子路径/查询串）采纳；`http://`、非默认端口、大写域、其它子域、其它域、`notaurl`、`//evil`、`user@host`、`host.evil.net`、`%2f`、`../` 全部回落站点根 ⇒ 未发现开放重定向绕过。

## 唯一理论前提
必须拿到 Google 为该 client_id **真实签发**的 id_token（需真实 Google 账号完成一次授权）。此后 `/auth/v1/callback?code=...` 会真实向 Google 兑换（假 code 返回 `Unable to exchange external code`），说明兑换在服务端完成。**