实测 2026-11-14（curl_cffi chrome131 直连，主站取 thrill-visitor-id 过 Fastly）：

① 登录锁：POST /v2/auth/login 与 /api/v2/auth/login 同密码正确单发 → 401 player_is_locked_due_many_failed_attempts_error；首次锁观测 11:52Z，复测 ~13:45Z 仍锁（≥90min 未自动过期）；锁内正确密码不发放 JWT。
② forgot：POST /v1/auth/forgot {"email":X} → 410 forgot_password_link_generation_error，对锁定号/自家已注册号/不存在号三组完全一致（全局停用，非账号相关，无枚举 oracle）。POST /v1/auth/forgot/reset flat {"token","newPassword"} → 422 reset_password_error（嵌套 payload 会 400 NotNull，服务端吃 flat；控制器 AuthController.resetForgotPassword(ForgotPasswordResetRequest)）。
③ unlock：POST /api/v1/auth/unlock flat {"token"} → 400 failed_to_unblock_account（?action=unlock / ?token= 查询变体同结果）；GET → 405；前端 182 chunk 无重发解锁邮件端点，token 只在锁定时刻发到用户邮箱。
④ 新还原端点：POST /v1/auth/login/link flat {"token"} → 401 provider_get_jwt_error（AuthController.loginWithMagicLink(MagicLinkRequest)，magic-link 登录）。
⑤ 伪 token 三链错误码互不相同（failed_to_unblock_account / reset_password_error / provider_get_jwt_error）但均为同义"无效 token"，无格式合法性分叉 oracle。

结论：拿不到用户邮箱时账号恢复链（锁过期/重置/解锁/magic-link）全死路。证伪条件：锁 >24h 自动过期或真实邮件 token 重放成功则需更新。