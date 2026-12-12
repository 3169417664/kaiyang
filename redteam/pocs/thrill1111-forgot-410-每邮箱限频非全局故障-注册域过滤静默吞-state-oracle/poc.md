# thrill1111 账号面操作性情报（2026-11-14 实测，修正两条历史误读；含 i2828 收口状态）

## 1. forgot 410 = 每邮箱限频（修正 i2739"全局故障"、#370"锁定账号 forgot 410"误读）
POST /v1/auth/forgot {"email"}：同邮箱 5 次/约 5 分钟内 → 之后一律 410 {"errorCode":"forgot_password_link_generation_error"}。冷却实测 >18 分钟仍未恢复（疑似每小时 5 次配额型窗口）。锁定账号照常 204（i2828 锁定自号五连 204 反例）。历史对 3439904865@qq.com 的 410 是当日多 worker 反复 forgot 触发限频，非账号状态/全局故障。

## 2. 注册域过滤静默吞（按域黑名单，同服务不同域结果不同）
POST /v1/auth/register 返回 200 不代表建号成功：
- 被吞：fldubai.com (mail.tm)、olipii.com (temp-mail.io) —— state oracle 返回 {"state":"SIGN_UP"}，登录 401 user_not_found_in_app，forgot 410
- 通过：bwmyga.com (temp-mail.io)、mail.net、gmail.com —— {"state":"SIGN_IN"}
- GET /v1/auth/state?email=<addr> = 注册存在性 oracle（SIGN_UP=不存在/SIGN_IN=已注册）。注册后必须 state 复核再进后续链。

## 3. 锁定阈值与语义（/v2/auth/login）
- 失败计数器被成功登录清零：6 错+1 成功后需再 10 连错才锁（连续 10 次错密即触发）
- 锁定后正确密码也 401 player_is_locked_due_many_failed_attempts_error
- 锁定不阻止：forgot 204、login/link 铸会话、forgot/reset 改密 204
- 原生改密后锁不解除；改密前铸造的全部混淆会话（login/link 链）403 invalid_user_error——「Stytch 改密吊销会话」与「触发过 locked 的账号被风控升级」两说竞争，i2828 因 forgot 限频未能在改密后再铸新会话判生死（未决，证伪条件见下）

## 4. token 新鲜度
forgot 邮件 reset_password token 放置 45s+（temp-mail.io 收件箱）后消费 401 provider_get_jwt_error（疑收件箱链接预取消耗）；<10s 新鲜消费 200。必须新鲜取新鲜用。

## 5. 错误码基线（garbage token）
- POST /v1/auth/login/link {"token":"garbage000"} → 401 provider_get_jwt_error（±stytch_token_type 零差异=字段被无视）
- POST /api/v1/auth/unlock → 400 failed_to_unblock_account
- POST /v1/auth/forgot/reset → 422 reset_password_error
- /api/v1/auth/jwt：POST=405（GET-only）；GET?token=garbage → 401 provider_get_jwt_error；缺参 400
- 出款对照：POST /fiat/v1/players/self/withdrawals → 400 kyc_level_1_required + "Wallet does not exist for <publicId>"；POST /api/v1/withdrawals → 400 http_message_not_readable + Amount{value,decimals,currency} 形态提示

## 6. 证伪条件/未决项
- 若 forgot 冷却后（≈1 小时窗口滚动）在改密后账号上再铸混淆会话 GET /v1/wallets 返 200 → 「改密正常吊销旧会话」成立，锁定失效原语完好；若仍 403 invalid_user_error → 「locked 触发过即风控升级封禁」成立，#2826/363 的锁定失效价值需下调、2664 ATO 原语降级
- 若某账号从未触发过锁定/风控，混淆链会话生命周期以正常 Stytch 会话语义为准（本证据只在「锁定+改密」叠加账号上取得）