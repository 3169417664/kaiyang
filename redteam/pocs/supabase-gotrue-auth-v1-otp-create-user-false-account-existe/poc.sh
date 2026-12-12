# Supabase GoTrue /auth/v1/otp 邮箱账号存在性 oracle（create_user=false）

## 0) 适用条件
- 目标前端 bundle 内有公开 anon JWT（`role=anon`），零注册即可用。
- 目标开启 email OTP 渠道（可直接按 §1 两发试；`/auth/v1/settings` 可看 `external.email`）。
- 直连 `https://<ref>.supabase.co`，`curl --noproxy '*'`。

## 1) 两发判定（核心）
```bash
export REF=<project_ref> ANON=<anon_jwt>

# 1.1 已注册邮箱
curl -sk --noproxy '*' -X POST "https://$REF.supabase.co/auth/v1/otp" \
  -H "apikey: $ANON" -H 'Content-Type: application/json' \
  -d '{"email":"<KNOWN_REGISTERED_EMAIL>","create_user":false}' -w '\nHTTP=%{http_code}\n'
# → HTTP 200，body = {}

# 1.2 不存在邮箱
curl -sk --noproxy '*' -X POST "https://$REF.supabase.co/auth/v1/otp" \
  -H "apikey: $ANON" -H 'Content-Type: application/json' \
  -d '{"email":"nx<unix_ts>.notexist@example.com","create_user":false}' -w '\nHTTP=%{http_code}\n'
# → HTTP 422
# {"code":"422","error_code":"otp_disabled","msg":"Signups not allowed for otp"}
```

## 2) 判据表
| 响应 | 含义 |
|---|---|
| `200 {}` | 邮箱**已注册**（OTP 分支走通） |
| `422` `error_code=otp_disabled` / `Signups not allowed for otp` | 邮箱**不存在**（未命中用户，回落注册分支且 signup 被关闭） |

两个判据靠响应码 + error_code 双差异，不依赖响应长度/时延，批量跑稳定。

## 3) 对照，排除请求形态影响
```bash
# 同端点 phone 形态：手机侧被 device 门禁统一拦，与邮箱判据互不干扰
curl -sk --noproxy '*' -X POST "https://$REF.supabase.co/auth/v1/otp" \
  -H "apikey: $ANON" -H 'Content-Type: application/json' \
  -d '{"phone":"+10000000000","create_user":false}'
# → 500 {"code":"23514","message":"Device verification required..."}
```
- 已注册邮箱 + `create_user` 缺省 → 仍 `200 {}`（说明 `create_user=false` 不是判定必需条件），但显式 `false` 可避免对不存在邮箱产生建号副作用。

## 4) 失败时的常见原因
- 全部 `200 {}` → 该部署 OTP 自助注册开启（不存在邮箱会被建号）：此 oracle 不成立，且注意副作用。
- 全部 `422 otp_disabled` → email OTP 渠道关闭；改用 `/auth/v1/signup` 的 422 / identities 判据。
- `401` / `403 Invalid API key` → anon 与 ref 不匹配或已轮换，回前端重取。
- `429` → 有限流，降速或换出口。
- `500 23514` 且 hint 提到域名策略 → 那是 signup 侧域名拦截，不是账号状态，别混判。

## 5) 边界与稳定性
- 只判「邮箱是否已注册」，不泄露口令或任何账号属性；不需要提交任何口令，不触发登录失败计数。
- 与 `/auth/v1/signup`（422 `user_already_exists` / identities 掩码）、`/auth/v1/token`（`email_not_confirmed` 是口令正确性 oracle，不是存在性）为三条**独立**通道，可交叉印证。
- 实测 10 次内未出现 429/锁定；未做长时间批量压测，批量前先确认限速。