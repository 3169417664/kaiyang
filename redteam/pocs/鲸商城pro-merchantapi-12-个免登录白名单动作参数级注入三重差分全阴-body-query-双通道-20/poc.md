# 负面情报：merchantApi 免登录白名单参数注入全阴

## 覆盖动作（12）
user/login、user/forget、user/findUsername、user/checkSafeMode、
User/checkUserInviteCode、User/checkUserInviteToken、sms/send、email/send、
common/captchaStart、common/captchaImg.html、common/captchaCheck.html、message/unReadCount

通道：`/.well-known/..%2findex.php/merchantApi/...`（ThinkPHP 旁路）

## 载荷集
normal / `'` / `' AND '1'='1` / `' AND '1'='2` / `' AND SLEEP(3)-- -` / `' AND SLEEP(3)#` / `' AND BENCHMARK(6000000,MD5(1))-- -`
补充：SLEEP(5)、无引号 `AND 1=1`/`AND 1=2`、`AND 1 AND SLEEP(5)`、数组入参染色。

## 结论
- 全部参数（username/email/mobile/invite_code/invite_token/code/ticket）在 body 与 query 两通道均无布尔真假分叉、无时延，响应逐字节等于基线 → 判非注入。
- checkSafeMode 恒 `safe_mode:0`（admin/真实商户/不存在/空 全同字节）= 空壳，非存在性 oracle。
- findUsername 对任意 email 同回 88B「请提供邮箱或手机号及验证码」，无邮箱存在性分叉。
- captchaImg.html?key= 精确匹配：正常 key 出 1569B PNG，任何变异/不存在 key 均 0B 且无时延。
- captchaCheck 跨会话 key 与伪造 key 同回「验证码不正确」。
- unReadCount 401 在参数处理前返回，IDOR 不可测。
- merchantApi/system/config 免登录 2698B，key 参数被忽略，无 DB/短信/邮件/支付密钥字段。
- 新观察：merchantApi/user/login 有 IP 级限流「操作频繁请10分钟后重试」（第 6 发起），商户口令喷洒需按 IP 控速。

## 复用口径
后续不要重跑同型差分；merchantApi 免登录面只剩「有效 ticket 下的 sms/email 存在性 oracle」与「system/config 配置读」两类已知低价值面，两者均已有历史实测。