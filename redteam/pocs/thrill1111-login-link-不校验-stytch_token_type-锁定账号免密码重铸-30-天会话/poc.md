# Thrill1111 Stytch token 类型混淆全配方（2026-11-14 实测）

## 链路
1. POST /v2/auth/login 错误密码×10 连发（≥3.4s 间隔；计数器被成功登录清零，中途不得夹成功登录）→ 账号锁定
2. 锁定确认：正确密码登录 → 401 player_is_locked_due_many_failed_attempts_error
3. POST /v1/auth/forgot {"email":...} → 204（同邮箱 5 次/5 分钟后 410 forgot_password_link_generation_error=限频，冷却>8 分钟）
4. 邮箱取 "Thrill - Reset Your Password"，从 stytch.com/v1/magic_links/redirect?...&stytch_token_type=reset_password&token=<T> 提取 T；<1 分钟内消费（放置 45s+ 在临时邮箱侧会被预取消耗 → 401）
5. POST /v1/auth/login/link {"token":"<T>"} → 200 空体 + Set-Cookie token=<RS256 JWT 30天>
   JWT claims: role=PLAYER, publicId 同密码登录, authentication_factors=[{"type":"magic_link","delivery_method":"email"}]
6. 哨兵：GET /v1/wallets?fiatCurrency=USD（仅 Cookie）→ 200
7. 锁不因铸会话解除；forgot 限频允许范围内可随时重复 3-5 免密码重铸会话

## 边界矩阵（reset_password token 为源）
| 端点 | 结果 |
|---|---|
| /v1/auth/login/link {token} | 200 会话（核心混淆口，stytch_token_type 字段完全被无视，显式 login/reset_password 均 200）|
| /api/v1/auth/unlock {token} | 400 failed_to_unblock_account（拒绝且不消耗 token）|
| /v1/auth/forgot/reset {token,newPassword} | 204 原生改密成功；锁不解除；改密吊销此前全部会话（403 invalid_user_error）|
| /api/v1/auth/jwt | 换发口是 GET（POST=405）；GET?token= 对 reset/garbage 均 401 provider_get_jwt_error |
| login 型 token 反向打 reset | 无未鉴权 login-token 发信口（passwordless=false、otp 403），不可测 |

## 前置穿透
curl_cffi chrome131 + trust_env=False，先 GET https://thrill1111.com/ 预热同会话过 Fastly（裸 curl 403 request_denied）。

## 注册域过滤（拿自控邮箱时注意）
fldubai.com(mail.tm)/olipii.com(temp-mail.io) 注册 200 静默吞（/v1/auth/state?email= → SIGN_UP=无用户，登录 user_not_found_in_app）；bwmyga.com(temp-mail.io)/mail.net/gmail.com 正常建号（SIGN_IN）。/v1/auth/state?email= 可作注册存在性 oracle。