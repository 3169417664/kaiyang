# Supabase GoTrue /auth/v1/otp（create_user=false）零副作用邮箱注册状态枚举 oracle

## 原理
站点启用 magiclink/OTP 登录但禁止 OTP 注册时，POST /auth/v1/otp 带 create_user=false：
- 已注册邮箱 → 走 magiclink 发送分支，返回 200 {}
- 未注册邮箱 → 撞上注册禁用，返回 422 {"code":422,"error_code":"otp_disabled","msg":"Signups not allowed for otp"}
凭状态码/响应体即可**匿名**（仅需公开 publishable apikey，无需账号/JWT）批量判定任意邮箱是否在该站点注册。

副作用画像（与 signup 差分通道互补，见同库 id=758 supabase-gotrue-signup-邮箱枚举）：
- 不存在分支：不创建账号、不发邮件 → **零副作用**（signup 通道的不存在分支会真实建一个未确认账号，有写噪声）
- 存在分支：向该邮箱真实发送一封 magiclink 邮件（有轻微邮件噪声；signup 通道的存在分支则是静默的）
- 组合用法：要"无痕判存在"用 signup（存在分支静默），要"无痕判不存在"用 otp（阴性零副作用）。

## 前置条件
1. 前端 bundle 内置的 publishable apikey：`curl -s https://<TARGET>/assets/*.js | grep -o 'sb_publishable_[A-Za-z0-9_-]*'`（本靶 key 已记录于同库 id=758 条目；公开性质非机密）。
2. Supabase 数据面 host（<proj-ref>.supabase.co，或 Lovable 网关域，两入口表现一致）。
3. 项目开启了 OTP/magiclink 登录且**禁止了 OTP 注册**（"Signups not allowed for otp"）——否则不存在邮箱也回 200，oracle 失效。

## 请求与判据
```http
POST /auth/v1/otp HTTP/2
Host: <proj-ref>.supabase.co
apikey: sb_publishable_<key>
Content-Type: application/json

{"email":"<候选邮箱>","create_user":false}
```

| 响应 | 判定 |
|---|---|
| 200 {}（该邮箱随后收到 magiclink 邮件） | 已注册 |
| 422 {"code":422,"error_code":"otp_disabled","msg":"Signups not allowed for otp"} | 不存在（零副作用） |

curl 一发：
```bash
curl -s -w '\nHTTP %{http_code}\n' -X POST 'https://<proj-ref>.supabase.co/auth/v1/otp' \
  -H 'apikey: sb_publishable_<key>' -H 'Content-Type: application/json' \
  -d '{"email":"<候选邮箱>","create_user":false}'
```

## 本靶实测（2026-11-05，task#45 finding#250，Lovable Cloud 托管 Supabase 项目）
- 自有已注册 1dmmor4jt8@fldubai.com → 200 {}（mail.tm 受控收件箱随后收到 magiclink 邮件）。
- 随机不存在 zz-never-exists-8200@fldubai.com → 422 otp_disabled，不建号、不发信。
- Supabase 直连与 Lovable 网关（c--89cce902-94dd-41a2-b501-a3210d79004d-prod.lovable.cloud）两入口判据一致。
- 对照通道 POST /auth/v1/recover：存在/不存在邮箱均 200 {}，无差分（已证否，别重走；同库 id=758「相邻面阴性」同记录）。

## 失败时的常见原因
- 不存在邮箱也回 200：项目允许 OTP 注册（create_user=false 未触发禁用）→ 无差分，改走 signup 通道（同库 id=758）。
- 400/422 缺 email 或格式非法：参数问题，非枚举信号。
- 项目对 /auth/v1/otp 开了 captcha（需 gotrue_meta_security.captcha_token）→ 需带 token 或转其他面。
- 站点限速：低频（≤1 req/3s）并轮换出口。

## 与同库相邻条目
- id=758 supabase-gotrue-signup-邮箱枚举：signup 响应差异通道（role/identities，存在分支静默、不存在分支真建号）。
- id=748 supabase-postgrest-rpc-has-role-idor：拿到用户 UUID 后确认其角色/管理员身份。
- id=747 supabase-security-definer-rpc-审计：RPC 越权预言机与 UUID 收割面打法。