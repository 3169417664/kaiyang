## 前端契约（0.xubT2YKc.js 静态还原）
- gd() 从 OAuth 回调 URL 取 `stytch_token_type=oauth` + `token`（+return_url），app 启动时 Mu() 调 `GET /v1/auth/jwt?token=<raw>`，t.ok 即 postMessage('signed-in') 建立会话（后端 Set-Cookie 自家 30 天 JWT）
- 前端预期业务错误码：`player_self_excluded` / `player_self_excluded_cooldown`（自禁用校验在换发成功后发生，无有效 token 不可达）
- `stag`/`referral-code` cookie 以 Path=/v1/auth/jwt（及 /api/v1/auth/jwt）精确作用域在该口被读取（归因注入面，需换发成功才生效，独立价值低）
- `/api/v1/auth/jwt` 前缀形存在（cookie Path 证实），同一后端 nginx 剥前缀，行为等同

## 实测错误码矩阵（32 发 API 请求，全部 x-cache: MISS via varnish，间隔 3.4s，同罐 thrill-visitor-id）
| 输入 | 响应 |
|---|---|
| 无 token 参数 | 400 {"detail":"Required parameter 'token' is not present.","instance":"/v1/auth/jwt"} |
| 仅 provider_token / session_token / stytch_token / id | 同上 400（参数名严格=token，其余名被无视）|
| POST /v1/auth/jwt（JSON 含 token）| 405 {"detail":"Method 'POST' is not supported."} |
| 以下一切 token 值 | 401 {"details":[],"errorCode":"provider_get_jwt_error","message":"Cannot get JWT"} |

被 401 均匀吞掉的 token 形态（零差分）：空串；短垃圾 x；合法形态伪造 secret-token-live-000...0 / secret-token-test-000...0（带不带 stytch_token_type=oauth 均同）；自号新鲜有效 JWT（当场登录 200 取得，claims publicId=01a1d9ef-6b64-7249-a583-be6ec6bfb896 role=PLAYER iss=stytch.com）；creds.json 旧 JWT；自号 publicId；自号 email；session-live-<uuid> 形态；/chat/v1/chat/token 现取的 Stream HS256 JWT（user_id=publicId）；payload 篡改 role=ADMIN（签名原样=失效）；alg=none 自身 claims；alg=none + 他人(hensbustz 01a004a7-...)身份；名册他人标识 hensbustz/dezidegen 的 username 与 publicId 四形态；已知真实存在邮箱 3439904865@qq.com（锁定号）。

## 对照组（防伪）
- 同罐 Bearer 新 JWT GET /v1/wallets → 200 钱包列表（矩阵非全局限流/WAF 伪影，会话有效）
- A1(400 缺参)/A3(401 provider 错)/G1(405) 三种不同响应证明穿透到 Spring 应用层
- 探针脚本+每发响应原文：/opt/artex/data/tasks/21/i2811/{probe_jwt_exchange.py,probe_round2.py,probe_log.jsonl,results.json,results_round2.json}

## 判定（负面情报）
该口后端动作=「token 原样交 provider(Stytch) authenticate 换 thrill JWT」。Stytch 拒绝一切无效值且后端不回传差分 → 攻击者可见判定位仅 2 个：参数存在性(400)、方法(405)。无用户枚举预言机、无签名绕过(alg=none/篡改被拒)、无会话生命周期刷新（连自家有效 session JWT 都不吃）。唯一合法输入=OAuth 流程产生的单次短时效 secret-token-live-...，仅经 Stytch 白名单回调域投递（配合已证 #2772：Thrill 后端 redirect_url 零校验但 Stytch 白名单锁死 no_match_for_provided_oauth_url/query_params_do_not_match/invalid_login_oauth_url）→ 劫持他人 OAuth 回调 token 的路径在 Thrill 侧与 Stytch 侧两端均闭合。

## 证伪条件
① 任一非 Stytch-secret-token 形态返回 200+Set-Cookie（尤其 alg=none/篡改 claims/他人标识）→ 本矩阵作废；② 若 401 provider_get_jwt_error 实为边缘统一拦截——已被同罐 wallets 200 对照与三差分响应证伪；③ 若 Stytch 侧后续引入 token 形态判别回显，需重测伪造形态组。