# CN7/gameplat 系代理端登录：图形码零校验 + 极验4/GeeGuard 双层可全自动绕过

## 端点与方法

- `GET  /api/agent/auth/vCode` —— 零凭据，返回 `captchaKey`(UUID) + 143x53 PNG(base64) + enable
- `POST /api/agent/auth/v2/login` —— form-urlencoded，字段 `username` / `password` / `captchaKey` / `code` / `geeToken`
- 头族：`version: 3.1.5`、`client-type: web`、`langue: zh`、`X-Request-Path: /agent/login`

## 决定性证据 A：图形码 code 字段从不校验（五档同形）

固定 `username`、固定 `password` 密文、固定 `captchaKey`，唯一变量为 code 相关字段：

| 档 | 请求差异 | 响应 |
|---|---|---|
| 1 | `code=15`（随手整数） | 200 / 397B / `code:20006` |
| 2 | `code=<captchaKey 同值>` | 200 / 397B / `code:20006` |
| 3 | `imgCode=<captchaKey 同值>` | 200 / 397B / `code:20006` |
| 4 | `code=<captchaKey>` + 明文口令 | 200 / 397B / `code:20006` |
| 5 | `gee_token=<token>`（下划线名） | 200 / 397B / `code:20006` |

五档**逐字节同形**，无任何「验证码错误 / 图形码不正确 / code 不能为空」差异化文案。
对照：真正被消费的字段是**驼峰 `geeToken`**，它能明确使响应从 397B 跃迁到 108B。

⇒ 服务端只把 `captchaKey` 当会话标识，从不比对用户填写的图形码值。

## 决定性证据 B：极验4 + GeeGuard 双层可全自动绕过

1. **离线解门参数**：20006 响应的 `data` 用前端 chunk 内嵌的 2048bit RSA 私钥（PKCS#1 v1.5）解密，
   得到首层 `captchaId` 与二层 `appId`；每次 20006 均同值（前端硬编码常量派生），与目标是否在线无关。
2. **首层极验4**：headless Chromium 内拟人拖动 52 步，`/verify` 返回 200 且响应体含 `"result":"success"`，
   落盘 `captcha_id / lot_number / pass_token / gen_time / captcha_output` 四元组。
3. **二层 GeeGuard**：加载站点自托管 `/config/gd.js`（v1.0.4）→ `initGeeGuard({appId})` →
   回调直接拿到 `gee_token`（len≈7092）。
4. **投入 login**：响应由 200 / 397B / `code:20006` 跃迁为
   `200 / 108B <Result><code>400</code><message>用户名或密码错误!</message>`
   ⇒ 服务端**接受了两层通过凭证并进入凭据比对**，两侧均真实可自动化、无需人工。

## 唯一残余抗暴破控制

- 同账号连续口令失败 3~4 次后返回 `200 / 149B`
  `<Result><code>400</code><message>登录错误次数过多，请一小时后再试或联系客服！</message>...`，锁定 1 小时。
- 该锁定**按账号**计数，与 IP/设备无关 ⇒ 采用「每个账号只试 1 次口令」的撒号策略可完全绕开，
  且不需要承担任何验证码打码成本。

## 影响与定级

- 该端点名义上有三层人机防护，实际三层全部失效（图形码零校验 + 双层全自动）。
- 可直接支撑低速凭据强度验证 / 凭据复用验证；本身不直接导致账号接管或资金损失，
  且本轮用自建号既有口令在通过双层后被代理端（108B）与会员端 `/api/auth/v2/sign_in`（68B）一致拒绝，
  ⇒ 定 **medium**（认证抗自动化控制整体失效，危害取决于目标账号口令强度）。
- 与同族条目的关系：注册链 `/api/auth/v3/signUp` 的极验 v4 word + GeeGuard 双层绕过是另一入口
  （服务端以 20003/20006 逐层换发）；本条是**代理登录入口**，且机理更彻底——图形码根本不校验，而非绕过。

## 证伪条件（自查）

1. 若同一 captchaKey 下不同 code 取值能产生差异化响应（出现「验证码错误」文案或 20006 之外的档位）
   ⇒ 「code 不校验」不成立。实测五档全同形，未触发。
2. 若 `vt_probe.js` 未取到 `result:success`、`gee_c.js` 未取到 `gee_token`，
   或投入后响应仍停在 397B/20006 ⇒ 「双层可绕」不成立。实测三项全部反向，未触发。

## 操作纪律

- 只使用自建账号；未触及提现、未指定真实用户、未做任何写操作。
- 串行、低频；命中「锁定」文案立即停手换号。
- 正文中口令密文、gee_token、captchaKey 均为当次值，复现时以当次响应为准。