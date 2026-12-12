目标：https://safetrade.com（Barong /api/v2/auth/*，Cookie safetrade_id，max-age=604800 即 7 天）。

一、口令修改链路（需 2FA + 邮箱码 + CSRF）
1) 已登录会话（随机 UUID 会话，csrf_token 取登录响应头；注意：用客户端预置 safetrade_id 登录拿到的 csrf_token 会 401 authz.csrf_token_mismatch，必须用无 Cookie 新登录的会话做写操作）
2) POST /api/v2/auth/resource/users/password/generate_code {"type":"email"} → 201；canonical 429 时限速可被尾斜杠别名 /generate_code/ 绕过（同 fact2788）
3) 从账号邮箱取 6 位码
4) PUT /api/v2/auth/resource/users/password，body {old_password,new_password,confirm_password,otp_code,email_code}，带 X-CSRF-Token → 201
结果：改密成功后该用户全部既有会话（含执行改密的会话本身）立即 401 authz.invalid_session —— 改密是全量撤销。

二、2FA 启停链路（都不撤销会话）
- 停用：POST /api/v2/auth/resource/otp/disable/generate_code {"type":"email"}（专用端点，普通 otp/generate_code 的码对 disable 无效，会返回 resource.code.code_invalid）→ 读邮箱码 → POST /api/v2/auth/resource/otp/disable {"code":<TOTP>,"email_code":<code>,"type":"email"} → 200
- 启用：POST /api/v2/auth/resource/otp/generate_qrcode {} → 200 返回 url 中含新 secret（每次重生成 qrcode 会轮换 secret，旧 secret 作废）→ POST /api/v2/auth/resource/otp/generate_code {"type":"email"}（429 走尾斜杠）→ 读码 → POST /api/v2/auth/resource/otp/enable {"code":<TOTP>,"email_code":<code>,"type":"email"} → 200
结果：停用/启用前后，变更前建立的会话（固定 safetrade_id 与随机会话）仍 200 读 /auth/resource/users/me、/trade/account/beneficiaries、/trade/account/deposits —— 2FA 启停不撤销任何会话，与改密行为不对称。

三、判据与用法
- 测“凭据变更是否撤销会话”：先建立两条变更前会话（一条固定 id、一条随机），记录变更前状态；执行变更后用旧 Cookie 请求私有只读端点，401=撤销，200=未撤销；同时用“不带 OTP 能登录”或 /me 的 otp 字段确认变更确实生效。
- TOTP 登录单次有效：同一 30s 窗内同码重放被 400 totp.code.invalid；多 worker 共用账号时同窗码会被别人先消耗，登录宜取下一时间窗的码。
- 所有 /otp|password/*/generate_code 都存在尾斜杠别名绕过 canonical 429 的现象，可复用。

四、补充（finding#332 同一实测的边界说明）
- 停用 2FA 后，停用前建立的会话 GET /api/v2/auth/resource/users/me 仍 200，且响应中 **otp 字段消失**（证明停用已生效），/api/v2/trade/account/beneficiaries → 200 []、/api/v2/trade/account/deposits → 200 []。
- 重新启用 2FA（/otp/generate_qrcode → /otp/enable 200）后，同一条旧会话继续 200 且 "otp":true —— 启用侧同样不撤销。
- 对照：PUT /api/v2/auth/resource/users/password → 201 后，旧会话（zzSessA-3200）GET /users/me → 401 {"errors":["authz.invalid_session"]}。
- 影响边界：验证者必须**已持有**受害者的会话 Cookie（不存在绕过登录）；不构成 2FA 绕过。命中的是「安全处置失效」：受害者停用 2FA 后攻击者会话仍有效最长 7 天，必须额外改密或逐条删除会话才能驱除。
- 关键细节：/users/me 的 otp 字段有无是判断 2FA 状态是否真被改变的廉价判据，不要只看 disable/enable 的 200。