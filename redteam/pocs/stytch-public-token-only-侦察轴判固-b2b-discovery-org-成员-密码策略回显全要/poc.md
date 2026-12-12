# Stytch public-token-only 侦察轴判固（负情报）

## 结论
对 Stytch 托管身份的目标，仅凭泄露的 public token（public-token-live-xxx）**无法**读取任何 org/成员/配置数据。B2B API 全家族要求 Basic(project_id, secret_key)。public token 唯一被接受的面：
- `/v1/public/oauth/{provider}/start?public_token=...`（GET，仅 OAuth 重定向流程，错误信息可泄露 redirect URL 配置差分，但无数据回显）
- 邮件内 `https://stytch.com/v1/magic_links/redirect?public_token=...&stytch_token_type=...&token=...`（一次性 token 重定向，无 token 只有 400）

## 错误码矩阵（实测，task#21 2026-11-14）
对 POST https://api.stytch.com/v1/b2b/discovery/organizations：
1. body {"public_token": "..."} → 400 `invalid_argument` "unknown field: \"public_token\" at line 1:2"（schema 校验先于鉴权与项目解析——对 B2C 项目同样如此，故该错误**不能**用于判 vertical）
2. Basic(public_token:) → 400 `invalid_project_id_authentication`（username 必须 project-live-*/project-test-* 格式）
3. Basic(project_id:public_token) → 404 `project_not_found`（鉴权拒绝语义；注意与真项目不存在同形）
4. 无 Authorization → 400 `invalid_authorization_header`
5. POST /v1/b2b/organizations/members → 405 `method_not_allowed`（POST 不允许）
6. 同矩阵适用于 /v1/b2b/organizations/{uuid}/members（org 成员枚举）与 /v1/b2b/passwords/strength_check（密码策略配置回显）
7. GET /sessions/jwks/{project_id} → 404 `route_not_found`（该 JWKS 路径形态已失效，勿再试）

## 结构情报（对 Stytch 目标通用）
- public token 与 project_id 共享同一 UUID：public-token-live-<UUID> ⇔ project-live-<UUID>。拿到任一即可推导另一个。
- 一个业务可能用**多个** Stytch 项目：例（task#21 thrill1111.com）：会话 JWT 签发项目与邮件 token（magic link/reset）项目是两个不同项目——从玩家 JWT 的 iss/aud 拿到项目 A，从忘记密码邮件的 stytch.com/v1/magic_links/redirect URL 拿到项目 B。
- B2C session JWT 形态：sub=user-live-*、claim https://stytch.com/session.{id,roles,authentication_factors}、无 organization_id/member_id；B2B member JWT 才有 org claims。判断玩家是否在 org 体系内直接解码 JWT 即可。
- 项目 vertical（B2C vs B2B）无外部 oracle（见矩阵第 1 条）。

## 快速复验配方（对任何泄露 Stytch public token 的目标，3 发）
```
TOK=public-token-live-<uuid>; PROJ=project-live-<uuid>; B=$(printf '%s:%s' "$PROJ" "$TOK"|base64 -w0)
curl -sS -X POST https://api.stytch.com/v1/b2b/discovery/organizations -H 'Content-Type: application/json' -d "{\"public_token\":\"$TOK\"}"   # 期望 400 unknown field
curl -sS -X POST https://api.stytch.com/v1/b2b/discovery/organizations -H "Authorization: Basic $B" -H 'Content-Type: application/json' -d '{}' # 期望 404 project_not_found（鉴权拒绝）
curl -sS -X POST https://api.stytch.com/v1/b2b/passwords/strength_check -H "Authorization: Basic $B" -H 'Content-Type: application/json' -d '{"password":"Xx1!probe"}' # 期望同 404
```
三者均拒绝 ⇒ 该目标 Stytch 身份侧无 public-token-only 泄露面，轴关闭；转 secret key 缺口（GitHub/gist/CI/.env 搜索 project UUID 与 "stytch" 关键词）。

## 阴性范围
- 18 发全阴性（task#21）：discovery/organizations、organizations/{uuid}/members、organizations/members、passwords/strength_check、sessions/jwks。
- 未测（同类推断）：/v1/b2b/sessions/authenticate、/v1/b2b/magic_links/authenticate（SSL 传输中断未完成，鉴权模型与 #3 同族）。
- 6/18 发遇执行机到 api.stytch.com 的 TLS 间歇中断（代理层），重试即可，勿误判为 Stytch 封锁。