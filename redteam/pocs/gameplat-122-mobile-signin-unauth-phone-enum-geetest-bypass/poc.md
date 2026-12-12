# gameplat / 122体育 5.6.9.7 —— /api/auth/v2/mobile/sign_in 未授权手机号状态枚举

## 结论（一句话）
`POST /api/auth/v2/mobile/sign_in` 完全不在极验（geetest）门禁的覆盖范围内：
匿名即可访问，且按手机号是否注册返回**两种不同业务文案**，因此是稳定的
「手机号存在性 oracle」。该端点同时是登录成功即下发 `accessToken/refreshToken`
的 handler，唯一残余门槛是短信验证码。

## 前置条件
- 目标为 gameplat / 122 体育系多租户前端（:443 域名或 :51668 等租户端口均可，
  同套前端 5.6.9.7）。
- 零凭据：不需要账号、Cookie、Authorization。
- 请求头必须与前端口径一致，缺头会被前置网关拦成 20000/401：
  `client-type: web`、`version: 5.6.9.7`、`timestamp: <毫秒>`、
  `sign: <任意 16 位 hex>`、`Xign: <RSA1024(秒级 epoch)>`、
  `device-id: <32 hex>`、`Origin`/`Referer` 同站、`Content-Type: application/x-www-form-urlencoded`。
- 本机挂代理时一律 `--noproxy '*'` 直连，否则代理页 200 会造成假命中/假阴性。

## 请求（已注册号 → 已通过手机号校验，只差短信码）
```
POST /api/auth/v2/mobile/sign_in HTTP/2
Host: <HOST>
Content-Type: application/x-www-form-urlencoded
client-type: web
version: 5.6.9.7
timestamp: <ms>
sign: 0123456789abcdef
Xign: <RSA1024(epoch秒)>
device-id: <32hex>
Origin: https://<HOST>

phone=13333333333&dialCode=86&smsCode=123456
```
响应：
```
HTTP 200
{"code":400,"message":"短信验证码不正确或已过期！","data":null,"succeed":false}
```

## 负向对照（未注册号 → 二态分叉即成立）
同一请求仅换 phone（可多打几个、也可试 dialCode 为空 / 带 +86 前缀）：
```
phone=13800138000&dialCode=86&smsCode=123456
```
响应：
```
HTTP 200
{"code":400,"message":"手机号错误，请联系客服！","data":null,"succeed":false}
```

## 判据
| 回显 message | 含义 |
|---|---|
| 短信验证码不正确或已过期！ | 手机号**已注册**（已过号码校验，卡在 SMS 码） |
| 手机号错误，请联系客服！ | 手机号**未注册** |

两条必须同主机、同头口径、同 body 结构对比才成立。

## 关键对照：极验 20003 是按端点配置的
同一主机、同一套头体打其它 auth 端点，都会回 `code=20003`：
```
POST /api/auth/v2/sign_in   → {"code":20003,"data":"<RSA密文>"}
POST /api/sms/v2/send       → {"code":20003,...}
```
即 20003 不是全局开关（租户 config 里 `enableGeetest=false` 也不生效），
而是**逐端点精确白名单**；`mobile/sign_in` 恰好是漏网的那个。
同族 signup 端点（`/api/auth/v2/signup`）实测仍被 20003 拦，别混为一谈。

## 为什么拿到枚举但拿不到 token
- 短信下发侧全断：`/api/sms/v2/send` 20003、`/api/ms/code` 与
  `/api/user/getSmsCode` 401，租户 config `smsSwitch=0`。
- 因此无法自造短信码，`mobile/sign_in` 停在「短信验证码不正确」分支。
- 一旦短信码可得（目标手机号可控、短信平台侧泄露/回显、内部人员配合），
  该端点即可直接换取 `accessToken` + `refreshToken` —— 它本身没有额外风控。

## 前端依据（口径校验）
登录 chunk（如 `69022.js`）中 `loginType=2` → `AuthService.phoneLogin`
→ `POST /api/auth/v2/mobile/sign_in`，body 字段
`{phone, smsCode, dialCode, captchaId, code, captchaKey}`；
成功分支 `setToken(data.accessToken)` / `setRefreshToken(data.refreshToken)`。
注意 `captchaId/code/captchaKey` 虽在 body 里，但服务端在该端点并不强制校验
（不带这三个字段同样能走到「短信验证码不正确」分支）。

## 常见失败原因
| 现象 | 原因 |
|---|---|
| `code=20003` | 打错端点了（signup/sign_in/send 都在门禁内）；或目标版本/租户不同 |
| `code=20000` / 401 | 缺 `client-type`/`version`/`timestamp`/`Xign`/`device-id`，被前置网关拦 |
| 200 但是代理/网关 HTML | 走了本机代理，必须 `--noproxy '*'` |
| 所有号码都回同一文案 | body 结构不对（必须是 form-urlencoded，`dialCode` 为 `86` 而非 `+86`） |
| `phone=+8613800138000` 回「手机号错误」 | 服务端按 dialCode 解析，号码要裸号 |

## 取证建议
- 枚举时每个号码只打一次（避免风控），间隔 ≥2s。
- 保留「已注册/未注册」两类原始响应 + 一条 20003 对照，作为三件套证据。