# 验码端无尝试次数上限

## 请求
```
POST /api/Site/ReSetPwdVerifyOTPV2 HTTP/1.1
Host: www.12bangkok.com
Content-Type: application/json

{"phone":"<已注册手机号>","otp":"000000"}
```

## 实测
- 连续 14 次提交错误 OTP：**全部** `HTTP 200` + `{"code":1109,...}`（约 161B），
  无 429、无锁定、无递增延迟、无验证码升级；
- 换 session/cookie 后行为一致 ⇒ 计数既不绑会话也不绑手机号。

## 附带判据
- 错误码恒定（本例 `1109`，外层 `ec` 前缀）且响应长度不变 ⇒ 「码错」与「码对」
  （码对时进入改密步，响应结构不同）构成稳定 oracle；
- 6 位 OTP 即 10^6 空间，配合发送端也不限频即可边发边试。

## 与同族条目的区别
kb#28958 记录 `ResetPasswordV2` **缺少再认证**（知道旧凭证即可改密）；
本条是 `ReSetPwdVerifyOTPV2` **没有尝试上限**（可穷举 OTP）。重置链上两个不同断点。

## 失败常见原因
- 目标启用 IP 维度限速 → 换出口再试，判断是否仅 IP 维度；
- OTP 与 request_id 绑定 → 必须复用同一 `request_id`，否则永远 1109；
- 走 mihomo → 按目标网络策略选 `--proxy http://127.0.0.1:17890` 或直连；
  录制代理返回 000 属假阴性。