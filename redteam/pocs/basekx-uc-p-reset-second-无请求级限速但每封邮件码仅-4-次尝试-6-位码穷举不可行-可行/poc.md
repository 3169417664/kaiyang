## 适用目标
basekx /uc/p 白标用户中心（www.basekx.com），reset/first → reset/second 重置链。

## 契约
- POST /uc/p/name/judge?userName=<email>&countryCode=86&geetest=<GeeTest v4 四元组> → judgeToken（绑定 username，TTL 约 4–5.5min；GeeTest tuple 一次性，被站点自身消费后不可复用——用 Playwright route 拦截 `**/uc/p/name/judge*` 可保住 tuple）
- POST /uc/p/reset/first  form username,telCountryCode,judgeToken → 200/126B，msg 即 prefixAuth `<uuid>#<email>_1`
- POST /uc/p/reset/second form prefixAuth,emailCode,newPassword,repeatPassword[,googleCode,phoneCode]（pw 为 RSA1024 PKCS1v15 base64）

## 实测矩阵（2026-11-18）
- 同一 prefixAuth 20 并发 ×2 轮（40 个不同随机 6 位码）：40/40 HTTP 200 / 65B `{"code":-1,"msg":"Email verification code not right","data":null}`；无 429、无 Retry-After、无锁定文案；X-Ratelimit-Burst-Capacity=10000，Remaining 9999→9985→9999；轮后单投仍 65B（非 120B Verification timeout）⇒ 票据始终有效、请求级无限速。
- 单请求延迟 2.7–5.0s，20 并发实测吞吐 ≈4–5 req/s（吞吐≈并发/延迟）。
- 码格式：12345 / 1234567 / 123456 / abcdef 响应逐字节相同（无位数/字符集前置校验）；仅空值返回 -2 `Please input verify code in email`。⇒ 6 位码空间 1,000,000，不因格式检查缩小。
- 发码限速：POST /uc/p/verify/code 3 分钟内 4 次（含 1s 间隔连发）全部 200/38B code:0，未触发 98B；既有事实 #9456 已证 HPP「非法首值+受害者第二值」可近乎无限绕过。

## 致命限定：每封邮件码最多 4 次尝试
i5835 同账号实测（读取真实邮件码）：
- 1–3 次错码 + 正确码 → code:0 成功；
- 4 次错码 + 正确码 → 仍 65B 错码；
- 换一张新 prefixAuth + 同一正确码 → 仍 65B（计数键=邮件码，不是票据）；
- 重发新码 → 全新预算。
⇒ 每次发码只买 4 次猜测机会。

## 量化结论
6 位空间 1e6；每码 4 次 ⇒ 完整覆盖需 250,000 封重发码 + 1,000,000 次校验（50% 期望：125k 封 + 500k 次）。
按实测 4–5 req/s：校验请求 ≥28h（50%）到 69h（全覆盖）；按 0.5 封/s 的发码绕过速率：125k 封 ≈70h；且每一封都是真实投递给受害者邮箱（垃圾邮件风控、成本、可感知性）。即使假设不存在每码上限（旧 fact#8646 模型），500k 校验 @5 req/s 也需 27.8h。
⇒ **不可落地的接管路径**；#363 的「验证码无尝试限制」应视为端点级设计缺陷，而非可利用的免口令接管。

## 复用/复核要点
- 需要自建已注册账号 + 可解 GeeTest；不要对真实用户发码。
- 判据：若 4 次错码后正确码成功、或校验吞吐稳定 ≥500 req/s、或找到不触发邮件的活码生成方式/多活码共享额外尝试空间，则本结论失效。
- 未测：googleCode / phoneCode 因子是否也共享 4 次/码上限（独立意图）。