# 白标交易所 Host 换租户后的认证面差异（aozx 边缘实测）

## 前置
- URL/SNI 固定为边缘白名单内任一品牌域（本例 https://www.aozx.com），仅改 `Host:` 头即可命中兄弟租户（megabit.vip / www.mgbx.com / www.mg250.net / aeget.com / basekx.com / tebbit.com；ekbit.com → 301 www.basekx.com）。
- 头：`platform: web` `version: 1.0.0` `tenantId: 10` `lang: zh-CN`；体必须 x-www-form-urlencoded。
- 有系统代理时必须 `curl --noproxy '*'`，否则边缘 TLS 被掐断得 000 假阴性。
- 随机 Host → 000 Empty reply（边缘 RST），不带 Host → 默认边缘域，别当阴性对照。

## 判据与实测
1) 发码极验失效（跨租户通用）：
```
POST /uc/p/verify/code  username=<任意@example.invalid>&telCountryCode=86&judgeToken=&smsType=SMS
→ 200/38B {"code":0,"msg":"success","data":true}
judgeToken=00000000-0000-0000-0000-000000000000 → 同样 success
缺 username 对照 → 48B invalid_username（证明进业务层）
同级关口：GET /uc/p/name/judge?userName=..&countryCode=86 → 73B "Please click to complete the verification"；POST /uc/p/login/first 空 judgeToken → 67B System busy
```
2) 发码配额按租户配置（同用户名串行 11 次，0.6s 间隔）：
- aozx / aeget / basekx：1–9 次 success，第 10 次起 98B "Too many requests. Please try again in one hour or contact support"
- tebbit：1–4 次 success，第 5 次起 98B
- megabit：11/11 success（阈值更高）
- 键为 username：被限流用户数分钟后仍 98B，换新用户名立即 success。
3) third/login 换票全租户关闭：
- 先用可重放钱包签名（message 与 nonce 无关，见 aozx wallet/valid 条）各租户取 uuid；
- `POST /uc/p/third/login token=<uuid或JWT>&loginType=WALLET|wallet` → 全部 76B "Third-party login is temporarily unavailable"；
- `/uc/p/oauth/third/login` → 403；四租户票打 `/uc/u/user/infos`（Authorization/x-token）→ 403 空体。
4) 租户间其它差异：
- megabit 系（megabit.vip/www.mgbx.com/www.mg250.net）的 `/uc/p/oauth/wallet/nonce`、`wallet/valid`、`oauth/third/before` 恒 54B "Interval Service Error"，但 verify/code、login/first、register 正常 → 该租户 OAuth 模块未配置/降级；
- `/uc/p/gt/init` 的 gt：aozx/aeget/basekx=a95c0bd8f4b06f3509bdc467c1a5c9b4、megabit 系=82191d0e665cc788f08afcd4972aa746、tebbit=32ecd18699c41d9ec763404c66ac7e20；
- 同一钱包地址在各租户签发的 JWT user.uuid 不同（aozx dca40144… / aeget 291c9fae… / basekx c9ba881a… / tebbit d536637c…）→ 第三方身份按租户隔离，票不通用。
5) 未观察到：name/judge 被极验挡住未形成账号枚举 oracle；verify/code 对存在/不存在地址均 success；register 同邮箱 8 次错 code 全部 invalid_verifyCode（未见锁定）。

## 利用定位
- 可直接复用：无凭据绕过 verify/code 极验触发发码，并按租户配额做邮件/SMS 轰炸或消耗目标账号小时配额；实际投递未验证（tebbit 负面情报曾见 success 不投递）。
- 不要误报：third/login 在全部已测租户关闭，wallet 票无会话价值；不要把 76B 关闭响应当"可用票"。

## 产物
/opt/artex/data/tasks/32/i10542/*.body|*.hdr（逐 Host 矩阵、ratelimit 序列、JWT 解码）。