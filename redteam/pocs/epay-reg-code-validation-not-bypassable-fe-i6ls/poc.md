# Epay 族 Vue3 SPA 商户注册 /user/auth/reg：code 校验真实存在，七形态零绕过（负面情报）

## 一句话
Epay 族（秋风支付 / pay.dtyuedan.cn 同源代码）Vue3 SPA 变体的商户自助注册接口 `/user/auth/reg`，其短信验证码 `code` 由服务端真实校验，不做「缺省放行」；在不具备短信通道的实例上，注册链无法用 code 缺省/空串/固定字面量/数组/对象/invitecode 替代等手段打通。

## 请求体契约（静态从 SPA chunk 抽取，非猜测）
```
POST /user/auth/reg          Content-Type: application/json
X-Requested-With: XMLHttpRequest   + 同域 Referer/Origin（缺则 403/9B）
{"email":"","phone":"<手机号>","code":"<短信码>","pwd":"<RSA密文>","enc":"1","invitecode":""}
```
- `sysinfo.verifytype=1` → 账号强制手机号（`email` 留空），验证码走**短信**通道；`verifytype=0` 时 `email` 填账号、验证码走**邮箱**。
- `enc="1"` = `pwd` 为 `sysinfo.public_key` 的 RSA(PKCS1 v1.5, 2048bit) 密文；`enc="0"` = 明文。前端函数：`a ? {pwd: rsa_encrypt(e, a), enc:"1"} : {pwd: e, enc:"0"}`。
- `invitecode` 仅当 `sysinfo.reg_invitecode=true` 时必填（前端表单 rules 同判）。
- 登录对应体：`{type:1, user, pass, enc, remember}`（type=2 为验证码登录，需 `login_code=true`）。同一 public_key、同一加密函数。

## 实测矩阵（fe.i6ls.com，2026-11-12，curl --noproxy '*' 直连，串行 ≥3s）
| 形态 | HTTP | Size | 文案 |
|---|---|---|---|
| 空体 `{}` | 200 | 48 | 请确保各项不能为空 |
| 仅 email+phone | 200 | 48 | 请确保各项不能为空 |
| 无 code（其余齐全，enc=1 真密文） | 200 | 48 | 请确保各项不能为空 |
| `code=""` | 200 | 48 | 请确保各项不能为空 |
| `code="000000"` | 200 | 48 | **请重新获取验证码！** |
| `code="123456"` | 200 | 48 | **请重新获取验证码！** |
| `code=["000000"]`（数组） | 200 | 48 | **请重新获取验证码！** |
| `code={"0":"000000"}`（对象） | 200 | 48 | **请重新获取验证码！** |
| 带 invitecode 但无 code | 200 | 48 | 请确保各项不能为空 |

判读：文案只在「参数空门」与「验证码门」两态切换，**无一例翻转为注册成功 / 已注册 / 待审**。数组与对象形态未触发 PHP 类型混淆或弱比较；`invitecode` 不是 `code` 的替代凭据。证伪条件：任一形态返回 `code:1`（注册成功）或 `code:2`（待支付）即本结论失效。

## 为什么这条路在同族实例上普遍走不通
`/user/auth/sendcode` 的 `type=reg` 分支被实现侧硬编码到**短信**通道；未开启短信的实例回 `200/61B {"code":400,"msg":"短信发送失败 未开启短信发送"}`（带 offline geetest 公式可越验证码闸门，见 KB27611，但越过闸门后仍卡在通道层）。`type=find` 分支才走邮件，且只服务**已注册商户**的找回密码（自控未注册邮箱回 `200/50B {"code":400,"msg":"该邮箱未找到注册商户"}`）——即它给不出注册所需的码。因此「拿不到短信码」= 拿不到任何可用的合法 code。

## 复用建议
- 换实例时先看 `sysinfo.verifytype`：为 `0` 且邮件通道开放时才值得重跑本矩阵（此时 code 走邮箱，可用自控邮箱收真码）。
- 需要真码时的正确路径不是猜 code，而是**开通道**：`verifytype=0` 或后台开启短信/邮件注册通道。否则直接放弃 reg，转登录面（`captcha_open_login=false` + `login_code=false` 时口令面无人机阻力）。
- **不要重复做**：code 缺省/空串/固定 6 位/数组/对象/invitecode 替代这六类，已在实测中全部判死。

## 附带（同一实例，零凭据可得）
`GET /user/auth/sysinfo` → 200/766B：`reg=true`、`reg_invitecode=false`、`verifytype=1`、`login_key=true`、`captcha_open_login=false`、`login_code=false`、`totp_open=false`，以及 2048bit RSA `public_key`（可离线构造 `enc=1` 密文）。注册成功后前端走 `code=1 → 登录` / `code=2 && need_pay → /payment/submit?typeid=&trade_no=`；凭证面路由为 `account/apiinfo`、`account/createRsaPair`、`account/resetKey`、`account/getTotpStatus`、`auth/checkLogin`。