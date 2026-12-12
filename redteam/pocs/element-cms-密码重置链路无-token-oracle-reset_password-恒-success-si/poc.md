# Element CMS 密码重置链路（money.com 实测）：无 token oracle，captcha 服务端校验

## 通道
```
curl -sk --noproxy '*' --resolve money.com:443:13.33.67.115 https://money.com/user/api/<action>
```
响应头 nginx/1.24.0 + x-powered-by: Element，无 cf-ray。

## 1. /user/api/reset_password —— 不是 token oracle
请求：`{"password":"AuditPass!2026","token":"<候选>"}`
- 任意非空字符串 → `200 {"status":"success"}`，t≈0.30s，无 Set-Cookie。
- 15 种可预测格式（md5/sha1/sha256(email)、md5(email:2026)、adam.hardy2026/2025、adamhardy、1、1001、UUID v4 大小写、base32(ts)、base32(ts-1h)、秒/毫秒时间戳）全部 success，零差异。
- 用该"新密码"登录已知账号 → `{"status":"fail","error":"Invalid email or password."}` ⇒ 未实际改密。
- token 缺失/空/null → `{"status":"fail","error":"Password and token are required"}`。
- token 为 JSON 数组或 4096 字节字符串 → 仍 success。
- **token 为 JSON 对象/数字/布尔 → 源站挂起，CloudFront 30.27s 回 504**；紧随的字符串请求 0.299s 200（类型特异，可作未授权 worker 占用面）。

## 2. /user/api/signin_state —— 忽略 token
对已知邮箱传 token="" / "null" / "aaa" / "0" 均返回 `{"state":"email"}`；三态只有 email / oauth / not_exists，反映注册与登录方式，不反映 token 有效性。

## 3. /user/api/forget_password —— 服务端 reCAPTCHA v3
- 已知邮箱与不存在邮箱用户返回完全相同：`{"status":"fail","error":"Please complete the captcha to proceed."}`（67B，t≈0.31~0.34s）⇒ 无账号枚举、无 token 签发可观测。
- 有效字段名 `__reCaptchaTokenV3`：传 DUMMYTOKEN → `{"status":"fail","error":"reCaptchaV3Failed"}`（服务端向 Google 校验）。
- 无效字段名：`__reCaptchaTokenV2` / `reCaptchaTokenV2` / `g-recaptcha-response` / `captcha` / `token` 均仍回 captcha 提示。
- Referer+X-Requested-With、X-Forwarded-For:127.0.0.1、用公开 sitekey 当 token 均无效。
- `/recaptcha/client.js` 的 SITE_KEY(6LeXDBsa…)/SITE_KEY_V2(6Lc41B8a…) 是 reCAPTCHA 正常公开值。

## 4. 链接投毒
- `Host: evil.example.net` → CloudFront 403 "The request could not be satisfied"。
- `X-Forwarded-Host: evil.example.net` → forget_password JSON 与 /user/reset-password/ 页面零回显；页面 size 恒 119623、money.com 绝对链接恒 164 条。

## 5. 重置页
`GET /user/reset-password/?token=空|x|md5(email)` → 均 200、119623B，body 仅差随机 SVG filter id，token 在页面出现 0 次；JS 仅调 resetPassword(password,token)，不存在独立 token 校验 action（check_token/verify_token/reset_token/validate_token/token_state 均 302 未知 action）。

## 结论
token 签发不可观测、不可预测、无可作判据的回显；链接投毒被 CDN 阻断。要继续拿会话应转向 captcha 绕过/真实员工渠道，或回到已成立的无锁定口令面。
