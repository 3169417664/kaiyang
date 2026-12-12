扩展复测（意图 #3171，2026-11-11，两个自建 role=user 账号，curl --http1.1 + Bearer，CF 403 重试穿透）：

端点族结论
- PUT /v2/users/user/{self}：用户自更新，服务端显式字段白名单。200 "Profile updated successfully" 但只写 name/phoneNumber（avatar 未测）。
- PATCH /v2/users/user/{self}：403 "You are not authorized to perform this action."（admin 路由）
- PATCH /v2/auth/privileges/{self}：403；PUT 同路径：404 路由不存在
- PUT /v2/auth/username/{self}：201 首次设置 username（一次性），已设置后再改 400 "Sorry, you cannot change your username."
- PUT /v2/users/user/update/{self}（username/email）、PATCH /v2/users/user/freeze/{self}、PATCH /v2/users/user/{self}?suspendUser=true：全部 403
- A 会话对 B 的 id 发 PUT/GET：403 "You don't have such privilege."

PUT /v2/users/user/{self} 中被静默丢弃的字段（逐字段测，写后回读零变化，同请求带新 name 作阳性对照且落库）：
role(admin/subAdmin/数组)、isAdmin、privileges、permissions、isVerified、KYC.isVerified、kycStatus、verificationLevel、hasWalletAccess、wallets(含超大数组)、wallet、balance、partnerPaymentBalance、partnerId、isPartner、levels.chairman.active、freeze.state、suspended、未知字段 zzzUnknownField。

影响验证：改字段后 GET /v2/users?limit=1、GET /v2/users/export-data?model=wallet、GET /v2/partners/payment?type=credit、POST /v2/edits/user/add/{self} 全 403；余额无变化。

边界线索：PUT /v2/users/user/{self} 不带 name 时 422 "Cannot read properties of undefined (reading 'length')"，handler 强依赖 body.name，带任意 name 才进入正常 200 分支。