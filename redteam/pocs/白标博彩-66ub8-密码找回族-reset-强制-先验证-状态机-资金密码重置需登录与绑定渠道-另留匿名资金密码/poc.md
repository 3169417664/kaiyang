静态（ub_web rspack chunk 609/329）：
登录密码找回：GET /ajax/customer/forgot-password/config → {recaptchaRequired:false}；POST .../email/send {name,email}；POST .../phone/send {name,phone}；PUT .../email/verify {email,verificationCode}；PUT .../phone/verify {phone,verificationCode}；PUT .../money-password/verify {name,moneyPassword,token}；POST .../reset-password {newPassword}（无账号字段，账号来自服务端已验证状态）。
资金密码重置（账号中心）：POST /ajax/customer/forgot-money-password/{email,phone}/send 无 body；POST /ajax/customer/forgot-money-password/reset {type:PHONE|EMAIL, bankAccountHolderName(可null), newPassword, verificationCode}。

实测结论：
- POST forgot-password/reset-password 跳过 verify（匿名或已登录）→ 400 BAD_REQUEST "forgot password state unverified"，无码重置不成立，登录态不能替代验证。
- POST forgot-money-password/reset 匿名 → 401 UNAUTHORIZED "user not login"；登录+错/空验证码 → 400 "输入信息有误，请重试"（需绑定邮箱/手机真实验证码；未绑定则 email/send 回 400 "email is not registered"）。
- 试玩门禁只卡设置资金密码（PUT /ajax/customer/money-password → 403 "试玩账号无法使用该功能"），不卡 reset 入口。
- 残留面：PUT forgot-password/money-password/verify 匿名可达、recaptchaRequired=false 下 token=null 也进入资金密码比对，错口令回 "资金密码错误"（可区分真假）；若账号未设资金密码或口令可猜即可改登录密码。属凭据强度面，需按目标 RoE 授权后再测。
跨账号令牌绑定因需真实验证码未验证（接码路线已证否）。