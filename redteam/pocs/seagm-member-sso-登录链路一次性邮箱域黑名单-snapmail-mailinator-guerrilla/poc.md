# 判定方法（可复用）
1) 走 acme 前缀穿越直达应用路由（--noproxy '*' --path-as-is）：
   GET  https://member.seagm.com/.well-known/acme-challenge/..%2f..%2fsso%2flogin   # 取 csrfToken（绑定 seagm_store_id）
   POST https://member.seagm.com/.well-known/acme-challenge/..%2f..%2fsso%2flogin%2fdo?origin=https%3A%2F%2Fwww.seagm.com%2F
        signin_type=email&account=<email>&password=<pass>&csrfToken=<32hex>
2) 判据：
   - 域被黑名单 → {"text":[["This email address is not allowed. Please contact customer service."]]}
   - 域放行但凭据错 → {"text":[["You have entered an invalid email or password."]]}
   - 处于 captcha 风险窗口 → {"text":[["Please verify you are not robot"]]}

# 实测矩阵（2026-11-18 17:xx UTC，8 个 IPv6 源）
| email 域 | 登录响应 |
|---|---|
| snapmail.cc（真/假账号） | This email address is not allowed |
| mailinator.com | This email address is not allowed |
| guerrillamail.com | This email address is not allowed |
| tempmail.com | invalid email or password（进入凭据校验） |
| gmail.com | invalid email or password（进入凭据校验） |
| Artx3397B2667@SnapMail.CC | 仍 not allowed（小写化后匹配） |
| @snapmail.cc.（尾点）/ @snapmail.cc%20 | Kindly enter a valid email address（格式校验先拒） |

# 影响
- 已知 KB 弹药「/sso/login/do 的 reCAPTCHA 仅在风险窗口内强制」在当前时点被叠加：即使不在风险窗口，一次性域账号也无法登录。
- 同批 7 个自控会员账号（8815134/8815150/8815158/8815489/8815422/8815149/8815029）App /app/auth/login 全部 400135（8815134/8815150/8815489/8815422 明示 Account was suspended），旧 user-token 403101，故 App userToken/paymentToken 备选通道同样不可用。
- 会话固定原语（/en-my/sns/app-sns?app_token=<任意值> 写入 Domain=.seagm.com 的 seagm_store_id）仍成立，但无成功登录路径可验证登录后是否轮换；固定会话读 /en-my/ucp/profile/info 仍是 guest（15644B 无 logout）。
- 需要会员 web 会话的复测点（UCP 字段、gift card 兑换、余额/订单可见性）继续被前置挡住；pay /create 的手机验证门仍有独立绕过路径（mini 自铸店铺 create-order→/mini/redirect，不依赖会员会话）。