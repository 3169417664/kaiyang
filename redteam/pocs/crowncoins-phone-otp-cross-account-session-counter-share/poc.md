# 手机 OTP 会话/尝试计数按号码全局共享 + start 发码节流按账号（跨账号锁死 + 轮换绕节流）

## 前置条件
- 两个可登录账号（本站匿名注册链可无限铸造账号，见同任务 finding 3911），下称 A、C。
- 出口必须为美国：响应头 cf-ray 须为 -LAX 后缀；若 CF 直接 403（body 为 "."）说明出口不对，先换 US 节点。
- 目标号码先经 isInUse 校验（isInUse=false 才是空闲可用号码）。
- 接口仅接受 POST body JSON；GET /v2/user/phone-otp/*?phoneNumber= 返回 404。

## 接口与请求形态
- `POST https://api.crowncoinscasino.com/v2/user/phone-otp/start` body `{"phoneNumber":"+1XXXXXXXXXX"}`
- `POST https://api.crowncoinscasino.com/v2/user/phone-otp/verify` body `{"phoneNumber":"+1XXXXXXXXXX","code":"XXXXXX"}`
- `POST /v2/user/check-phone-number` body `{"phoneNumber":"+1XXXXXXXXXX"}` → `{"data":{"data":{"isInUse":false}},...}`
- 头：`Authorization: Bearer <idToken>`、`Origin/Referer: https://crowncoinscasino.com`

## 复现步骤（A、C 为两个不同账号，同一目标号码）
1. A 连发 start（约 8 分钟内 4 次）：前 3 次 200 `{"data":{"status":"sent"}}`，第 4 次 429 `{"errorCode":3106,"name":"TooManyOtpAttemptsError"}` → start 存在发送节流。
2. 同刻用 C 对同一号码 start → 200 `{"data":{"status":"sent"}}` → **节流按账号计、不按号码**，换账号即可继续发码（发送节流绕过）。
3. A 立即 verify 错码 `{"code":"999998"}` → 400 3104 InvalidOtpError（而非 A 自己旧会话的 3138 PhoneOtpExpiredError）→ **A 命中了 C 刚创建的 pending 会话：会话按号码全局共享、跨账号可见**。
4. C 错码 ×2 → 3104、3104；A 第 4 次错码 → 429 3106 → **两账号共 4 次尝试落入同一 3 次额度：尝试计数器按号码会话共享**。
5. 等待 2-4 分钟后再 verify 错码 → 400 3138 `PhoneOtpExpiredError`「That code has expired」（OTP TTL 短；expired 判定优先于 429）。

## 利用面
- 跨账号 OTP DoS：对任意受害者正在验证的手机号灌满 3 次错码 → 受害者合法验证直接 429 3106，卡死手机绑定/出金 OTP 安全门（匿名账号无限铸造 → 可持续轮换实施）。
- 绕发码节流：轮换账号对同一号码持续触发 SMS（短信轰炸面）。
- 潜在叠加：若 start 重发保持同一验证码（未观测 SMS 内容、未证实），同一码可被多账号无上限试错爆破。
- 实测边界：profile 始终 phone:null / phoneVerified:false，**未实现 verify 绕过或绑定翻转**，本条不含账户接管面。

## 错误码语义（判据速查）
- 3104 InvalidOtpError（400）：错码且会话活着。
- 3106 TooManyOtpAttemptsError（429）：3 次额度耗尽（start 发送节流与 verify 尝试节流同码）。
- 3138 PhoneOtpExpiredError（400）：会话已过期（TTL 约 2-4 分钟）。

## 操作注意
- verify 请求间隔 ≥7s，避免混入无关的 IP 级风控。
- 全程记录 cf-ray 确认 US 出口。

## 失败时的常见原因
- CF 403 且 body 为 "."：出口非 US，换节点重试。
- 3138 而非 3104：会话已过期，重新 start 再试。
- 两账号 verify 各自命中自己会话（A 恒 3138 而非 3104）：站点已按账号绑定会话，"跨账号共享"不成立。
- isInUse=true：号码已被他人绑定，换号。

## 证伪条件
若 verify 错码时各账号只会命中自己账号的会话，或尝试额度按账号独立（第 4 次不 429），则"跨账号共享"不成立，只剩单账号 DoS 面。