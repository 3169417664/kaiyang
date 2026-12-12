# GFR 系博彩平台：REST 注册链绕过邮箱确认，307 Set-Cookie 直接签发完整 PASETO 玩家会话

## 原理
- `POST /api/promo/signup/json`（匿名可调）为扁平 snake_case JSON，**无需 captcha、无需邮箱验证、无需邮件确认**，直接下发一次性 register token（`<448hex>:<32hex>` 双段，约 481 字符）。
- `GET /api/promo/auth/register/<token>?su=%2F` 消费 token 的 **307 跳转响应**中，`Set-Cookie` 直接下发 `paseto=v2.local...`（~430B）与 `auth-token=<uuid>`；`Location: /?su=/#!/player/confirm-email` 里的 confirm-email **只是前端跳转门**，邮箱确认在后端根本不存在。
- 该 Cookie 即真实身份凭据：携带它 `POST /graphql` 可通过鉴权守卫，访问鉴权资金面接口（depositMethods / paymentHistory / payoutMethods）。
- 同轮 legacy GraphQL `mutation{signUp(...)}` 在此前被租户注册总开关 `E_GFR_REGISTRATION_NOT_ALLOWED` 拦截的路径上也可匿名建号（重放回 `auth.credentials.duplicate` 证明真实落库）。

## 前置条件
- 目标为 GFR 系博彩平台（错误码族 `E_GFR_*`：`E_GFR_REGISTRATION_NOT_ALLOWED` / `E_GFR_SYSTEM_ERROR`，GraphQL 错误 category=Gin/GinApi/security）。
- 全程匿名，无需任何账号/凭据；自建测试账号 ≤1（如 `qa<8位随机>@example.com`）。
- 出口 IP 需在目标允许地区（走代理池；地区封锁表现为 403/55B，出口抖动表现为 curl(56)，均不计应用层阴性）。
- 客户端指纹：`curl_cffi`（impersonate=chrome131）已实测可过；整条链必须**同一个 Cookie Jar**。
- 基线门禁 5 项先跑绿，排除 WAF 伪造 200：healthz 200/2B、`{__typename}` 200/31B、随机字段 400 `Cannot query field`、基线 A（匿名 signUpFinishV2）400/176B `player.user_is_not_set`、基线 B（匿名鉴权查询）401/167B `category=security`。

## 复现步骤（判据逐条）
1. 门禁：`GET /api/healthz` → 200，body=`ok`（2B）。
2. 基线 A（无 Cookie）：`POST /graphql`，body `{"query":"mutation{signUpFinishV2(input:{currencyCode:\"EUR\"}){__typename}}"}` → 400/176B `player.user_is_not_set`（后续判跳变的基准）。
3. 领匿名会话：`GET /`（curl_cffi chrome131）→ 307 → `/en`，Set-Cookie：`uuid=...; player_affiliation=casino; _spa-locale=en`（同一 Cookie Jar 继续）。
4. REST 注册：`POST /api/promo/signup/json`，Content-Type: application/json，body：
   `{"password":"Qa!9<8位随机>Zz","currency_code":"EUR","login":"qa<8位随机>","email":"qa<8位随机>@example.com"}`
   → 200/524B `{"path":"/api/promo/auth/register/<448hex>:<32hex>"}` —— 无 captcha/邮箱验证/邮件确认。
5. 【核心】消费 token：`GET /api/promo/auth/register/<token>?su=%2F`（同一 Cookie Jar，**不跟随跳转**）
   → 307，`Location: /?su=/#!/player/confirm-email`（仅前端门）
   → `Set-Cookie: paseto=v2.local.<~430B>; auth-token=<uuid>` —— 完整玩家 PASETO 会话在同一响应直接签发。
6. 鉴权面跳变验证：带第 5 步 Cookie `POST /graphql`，body `{"query":"{depositMethods{__typename}}"}` → 200/63B `DepositMethodsType`（匿名基线同查询 401/168B `category=security`）。
7. `{"query":"{paymentHistory{__typename}}"}` → 200/69B `PaymentHistoryResultImpl`。
8. `{"query":"{payoutMethods{__typename}}"}` → 400/600B `player.limit.crossed` / `E_GFR_SYSTEM_ERROR`，错误体含 `types:["player-required-requisites"]` 与 `states[].actual_to_at` 内部状态结构（已过 401 守卫落到业务层）。
9. 阴性对照：伪造 `paseto=v2.local.` + 200 个 A（格式合法但无效值）→ 401 `auth.credentials.expired` —— 与匿名 401 `You need to be logged` **不同码**，证明服务端把 REST 链下发的 Cookie 解析为真实凭据而非忽略。
10. legacy signUp 双参建号：`POST /graphql`，body：
    `{"query":"mutation{signUp(signUp:{credentials:{password:\"Qa!9<8位随机>Zz\",credentials:[{type:\"email\",value:\"qa<8位随机>@example.com\"}]},agreement:true},playerRequisites:{currencyId:2}){__typename}}"}`
    → 200/53B `SignUpResultType`（此前该路径被 `E_GFR_REGISTRATION_NOT_ALLOWED` 拦）；同凭据重放 → 400 `auth.credentials.duplicate` → 证明真实落库建号而非空操作。

## 判定成立的标准
- 第 5 步 307 的 Set-Cookie 同时含 `paseto=v2.local` 与 `auth-token=<uuid>`；
- 第 6 步相对匿名基线出现可控跳变：401/168B `cat=security` → 200/63B；
- 第 9 步伪造 token 得到 `auth.credentials.expired`（≠匿名错误码）；
- 第 10 步重放回 `auth.credentials.duplicate`。

## 失败时常见原因
- 403/55B：出口地区被封锁 → 换代理出口重试；
- curl(56)：出口抖动，重试即可；
- 带 Cookie 请求仍回 400/176B `player.user_is_not_set` → Cookie Jar 没接住第 3/5 步的 Set-Cookie（换 IP/会话也会掉，整链用同一 jar）；
- 第 5 步 token 失效 → token 一次性，第 4→5 步之间不要换会话、不要重复消费；
- `E_GFR_REGISTRATION_NOT_ALLOWED`：只拦 legacy GraphQL signUp 路径；REST `/api/promo/signup/json` 链不受该开关影响，优先走 REST 链；
- WAF 伪造 200 疑虑 → 用门禁 5 项（尤其随机字段必须 400 `Cannot query field`）排除。

## 证据溯源
- 2026-11-08 19:19–19:23 UTC，ARTEX 执行容器（Linux），curl_cffi 0.17.0（chrome131）经平台代理池直连，逐条请求-响应原文 append+flush 落盘任务 run.jsonl（当轮 24 行；历史对照 25 行含旧会话 Cookie 与 200 depositMethods）。全部 token/Cookie 为一次性会话值，本文仅保留截断指纹。