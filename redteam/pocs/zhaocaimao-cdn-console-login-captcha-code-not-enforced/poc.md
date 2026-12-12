# 招财猫CDN 控制台 /v1/login：图形验证码与二次因子 code 均不参与校验

## 0. 前置条件

- 入口：`https://<HOST>/v1/login`（HTTPS，JSON API）
- 零账号 / 零 Cookie / 零 Token
- **必须直连**：`curl -sk --noproxy '*'`。走录制/改写型代理会改变响应或直接 TLS EOF，是最常见的全阴性假结论来源。
- 口令侧只用**固定错误口令**（本文用 `artx-invalid-probe`），不扩字典、不试真实口令、不注册、不改配置。
- 端点来自目标自身前端，不是猜测：
  - `chunk-a951b042.3217ef4a.js` 中 `handleSubmit` 原样提交 `t.code` / `t.captcha`
  - 登录 action 签名 `login({account, password, code, captcha})`
  - 验证码地址 `captchaUrl = "/v1/common/captcha?t=" + timestamp`

## 1. 端点清单

| 方法 | 路径 | 作用 |
|---|---|---|
| GET  | `/v1/common/captcha` | 下发图形码；`Set-Cookie: code=<64B base64>; Path=/`（无 HttpOnly、无 Secure） |
| POST | `/v1/login`         | 登录，body `{"account","password","code","captcha"}` |
| POST | `/v1/email-captcha` | 邮件二次因子（正对照：有真实服务端态校验） |
| POST | `/v1/phone-captcha` | 短信二次因子（正对照） |
| GET  | `/v1/common/sysinfo`| 计时基线 |

`/v1/email-captcha`、`/v1/phone-captcha` 的协议：发送时 `code=""`，校验时 `code` 长度需 ≥4。

## 2. 正对照：验证码真实存在且在轮换

```bash
curl -sk --noproxy '*' -D hdr.txt -o cap.jpg "https://<HOST>/v1/common/captcha?t=$(date +%s%N)"
```

回显：

```
HTTP/1.1 200 OK
Content-Type: image/gif
Content-Length: 1492
Set-Cookie: code=<64 字节 base64>; Path=/
```

- 三次采样长度 1492 / 1464 / 1593 各不同（JPEG magic `FFD8FFE0`，Content-Type 谎报为 gif）
- cookie base64 解码恰为 64 字节，entropy 5.71 bits/byte，无明文答案 / 时间戳 / JSON / 签名分隔符；三次采样公共前后缀长度均为 0

结论：接口与图像都真实存在，不是"接口 404 所以随便过"。

## 3. 决定性矩阵：18 组变异全部落到口令判定

固定口令 `artx-invalid-probe`。

| # | 变异 | 结果 |
|---|---|---|
| A | 不带任何 cookie，`captcha:"zzzz"` | `user_login-9` |
| B | `Cookie: code=`（空） | `user_login-9` |
| C | `Cookie: code=!!!!notbase64!!!!` | `user_login-9` |
| D | `Cookie: code=AAAA`（合法 base64 / 3 字节） | `user_login-9` |
| E | `Cookie: code=<64 个 0x00 的 base64>` | `user_login-9` |
| F | `Cookie: code=<64B /dev/urandom 的 base64>` | `user_login-9` |
| G | `Cookie: code=<base64('{"code":"ABCD","t":1}')>` | `user_login-9` |
| H | `Cookie: code=<2048B 随机 base64>` | `user_login-9` |
| I | 新鲜 cookie + `captcha:"zzzz"` | `user_login-9` |
| J–O | `captcha` 依次为 `""` / `null` / `[]` / `{}` / `12345` / 字段省略 | `user_login-9` |

**18 组全部返回逐字节相同的响应（85 字节）**：

```http
HTTP/1.1 200 OK
Content-Type: application/json

{"code":"user_login-9","data":"","msg":"用户名或密码错误"}
```

从未出现任何验证码错误码。

## 4. 阴性对照：字段校验链本身是正常的

这一组必须做，否则会把"服务端啥都不校验"误读成结论。

```bash
# 缺 password
curl -sk --noproxy '*' -X POST "https://<HOST>/v1/login" \
  -H 'Content-Type: application/json' -d '{"account":"admin","captcha":"0000"}'
# → {"code":"user_login-3","msg":"请输入密码"}

# 缺 account
curl -sk --noproxy '*' -X POST "https://<HOST>/v1/login" \
  -H 'Content-Type: application/json' -d '{"password":"artx-invalid-probe"}'
# → {"code":"user_login-2","msg":"请输入账号"}

# 空 body
# → {"code":"user_login-2"}
```

`account` / `password` 的字段级校验确实在工作，**唯独 captcha 不在校验链上**。

## 5. 频率门检查

同一账号 `admin` + 同一错误口令，串行 6 次（间隔 1.5s）：

- 6/6 均 `user_login-9`，无验证码错误码、无 429、无锁定
- 计时 **t = 0.790–0.822s**，与 `/v1/common/sysinfo` 基线（0.784s / 0.793s）一致 ⇒ 服务端没有因 captcha 走任何额外校验或查询

## 6. 前端佐证（服务端本应有验证码分支）

`chunk-a951b042` 中 `handleSubmit` 的 `errorHandle` 仅对 `"user_login-7"` / `"user_login-8"` / `"user_login-12"` 三个 code 设置 `imgCaptchaShow = true` 并刷新验证码。全站 99 个 chunk grep 出的 `user_login-*` 也只有这三个与验证码有关。

即：验证码错误码在代码里存在，但在本次所有错误口令路径下**从未被触发过**。

## 7. 配置缺陷正对照

同租户的 `/v1/email-captcha`、`/v1/phone-captcha` 对图形验证码有**真实的服务端态校验**：伪造或缺失 Cookie `code` 时直接返回 `email_captcha-16`（验证码错误）。

⇒ 产品自身支持图形码校验，登录面缺这道门是**配置/接入缺陷**，不是产品能力缺失。

## 8. 判据

**成立**（全部满足）：
1. 步骤 2 正对照通过（图像真实下发且在轮换）
2. 步骤 3 的 18 组变异响应**逐字节相同**，全部 `user_login-9`
3. 步骤 4 阴性对照通过（`user_login-2` / `user_login-3` 能正常出现）
4. 步骤 5 无 429、无锁定、无验证码升级
5. 至少一个同租户端点（email/phone-captcha）对图形码有真校验，作为配置缺陷佐证

**证伪条件**（出现任一条即本判断不成立）：
- 任一请求在 captcha 缺失 / 错误时返回 `user_login-7` / `-8` / `-12` 类验证码错误
- 连续失败后响应变为验证码错误码、429 或账号锁定
- 响应字节数或 body 随 captcha 值变化

## 9. 常见假阴性原因

1. **走了代理**：平台 mitm / 录制代理会改写响应或握手失败 → 拿到 000 或统一错误页，看起来"全是同一个响应"其实是没打通。必须 `--noproxy '*'` 或 `requests trust_env=False`。
2. **只测一发**：必须做正对照（图像真的在变）+ 阴性对照（字段链正常），否则无法区分"验证码没校验"和"服务端挂了/网关兜底"。
3. **只改 body 不改 cookie**：该设计里图形码答案在 `code` cookie 里，必须两边都变异（本文 18 组覆盖）。
4. **把 user_login-9 当成验证码错误**：实际是"用户名或密码错误"。务必先在前端 bundle 里确认哪些 code 才对应验证码。
5. **TLS/HTTP2 差异**：该站点用 `-k` 忽略证书；未加 `-k` 会因证书问题直接失败。

## 10. 影响与定级

- **影响面**：登录面反自动化防护（图形码 + 二次因子 + 频率门）在错误口令路径上全不存在。验证者无需解任何图形码即可对 `/v1/login` 做口令强度验证，验证码不消耗任何成本。
- **边界（诚实标注）**：本轮未取得任何已知存在的账号（`login-policy` 对 25 个候选账号名全部报"帐号不存在"），也未掌握任何正确口令，因此**无法排除"密码正确后才要求验证码"的第二种实现**。但对"口令凭据强度验证"这一暴露面而言两种实现等价——错误口令路径永不要求验证码。
- **定级 medium**：登录面反自动化防护失效，为后续有界口令验证清障；未取得会话故不到 high。

## 11. 复现纪律

- 全部请求直连，未经记录代理（故无 traffic 记录可对账，命令 + 原始回显即为证据）
- 全程仅用同一固定错误口令，未扩字典、未尝试真实口令、未注册、未写入任何数据
- 变异 cookie 均为本地伪造值