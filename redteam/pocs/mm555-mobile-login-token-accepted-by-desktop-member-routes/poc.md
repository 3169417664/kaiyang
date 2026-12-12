# 移动端登录令牌被桌面会员路由直接接受（双登录面会话作用域未隔离）

## 现象
- 桌面线 `/Member/Login` 与移动线 `/Mobile/Member/Login` 名义上独立：桌面 token 访问 `/Mobile/*` 会 302 回 `/Mobile/Member/Login`。
- 但移动 `/Mobile/Member/AjaxLogin` 签发的同名 token cookie 被桌面会员路由直接接受 → 移动登录 = 全局会员会话，移动端成为进入桌面功能面的等价入口。
- 移动端本身仍强制 TOTP（mfaCode 为空返回 `{"State":-1,"Msg":"请输入MFA验证码!"}`），所以这是会话作用域扩权，不是免 MFA。

## 前置条件
1. 有效会员账号 + 密码。
2. 已绑定的 TOTP 种子（本地 RFC6238 推导 mfaCode）。
3. 可过源站 geo/CF 的出口（TW 网关实测放行）。
4. 移动登录需图形验证码 code 字段（从移动登录页取 vcode）。

## 复现步骤（判据逐条）
1) `GET /Mobile/Member/Login` → 200 / ~6KB《用户登录》(移动版)，JS 提交字段含 mfaCode。证明移动登录面存在且与桌面分离。
2) `POST /Mobile/Member/AjaxLogin?_=0.5`，body: `account=<user>&password=<pass>&code=<vcode>&mfaCode=<TOTP>` → 200 `{"State":1,"Msg":"登录成功!","Url":"/Mobile/Notices/Index","LoginInfo":{...,"ValidType":1}}`。证明移动线登录成功并签发 token cookie。
3) 同 token `GET /Member/Info`（桌面路由）→ **200 + 桌面版 HTML（含会员名、信用额度）**。这是核心判据：若返回 302 回登录页则不成立。
4) 同 token `GET /BettingList/UnCheckBetting`（桌面路由）→ 200 桌面未结注单页。证明移动 token 覆盖桌面业务功能面。
5) 反向对照：桌面 token `GET /Mobile/Member/Info` → 302 Location: `/Mobile/Member/Login`。证明共享是单向的（移动→桌面），桌面会话反而不被移动面接受。

## 证伪条件
若移动 token 请求桌面 `/Member/Info` 返回 302/登录页，则「移动登录=全局会员会话」不成立。实测为 200 + 66447B 业务页。

## 失败常见原因
- 出口被源站 geo/CF 拦截（需换 TW 等放行出口；登录失败一次出口进黑名单 TTL≥1.5-2h，立即弃出口）。
- TOTP 时间偏移导致 mfaCode 无效；登录过频会触发「登陆过于频繁」，等 65s。
- code 图形验证码过期，需每次登录前从移动登录页重新取。