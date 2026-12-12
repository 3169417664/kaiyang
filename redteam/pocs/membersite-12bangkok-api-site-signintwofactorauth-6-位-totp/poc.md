# 结论

`POST /api/Site/SignInTwoFactorAuth` 对 **6 位 TOTP** 的校验：
- **零频控 / 零失败计数 / 零锁定 / 零退避**：同一 `authToken` 连投 12 个错误码，12/12 逐字节同档 `200 / 173B / errorCode 109 / data:null / 0 Set-Cookie`，耗时无递增，无 429、无 Retry-After、无锁定码、无 CAPTCHA 插入；
- **累计 14 次失败后正确码仍 ec0 直通**并下发 `.EA.Public + .EA.Private`；
- **`authToken` 非一次性**：已成功登录消费过的 token 仍可再次换取一套**全新** `.EA` 会话；
- 账号的「15 次失败锁定」策略**只覆盖口令维**：错口令 → `ec1104` 且 `data.loginErrorCount=1`（文案明写 15 次锁定）；错 OTP → `data:null`，无 `loginErrorCount` 字段。

# 前置条件

1. 一个**已启用 TOTP 2FA 的自控账号**及其 TOTP secret（本地 RFC6238 / SHA1 / 6 位 / 30s 算正确码，用于正控）。
2. 出口能抵达应用层（本实例：Tor `socks5h 127.0.0.1:19071`，CA 出口 216.239.90.19）。直连或其它出口可能落 `301 → 12bet.uk` 地域伪影。
3. 串行 ≥2.8s/发，每发唯一 `cb` 参数（缓存破坏）。
4. 全程 `requests trust_env=False` + 显式 proxies（或 `curl --noproxy '*'`），不经平台 mitm 录制代理。

# 步骤 0 —— 口令阶段，取 authToken（正控前提）

```http
POST https://<brand-host>/api/Site/SignInV2?cb=<uniq> HTTP/1.1
Host: <brand-host>
Content-Type: application/json

{"userName":"<SELF_ACCOUNT>","userpwd":"<base64(口令)>"}
```

实测：`200 / 329B / errorCode 107 "login need 2fa"`
```json
{"errorCode":107,"message":"login need 2fa","data":{
  "twoFactorAuthenticationStatus":2,
  "email":"****<masked>@mailinator.com",
  "authToken":"<AT>",
  "loginErrorCount":0}}
```
无 `Set-Cookie` ⇒ 第二因子真实生效，不可跳过。

# 步骤 1 —— 正控：正确 OTP 换完整会话

```http
POST /api/Site/SignInTwoFactorAuth?cb=<uniq>
Content-Type: application/json

{"authToken":"<AT>","otp":"<本地 totp(secret)>","isRememberDevice":false,"isIndo12Bet":true,"isPHPSite":false}
```

实测：`200 / 154B / errorCode 0`
`Set-Cookie: .EA.Public=...; .EA.Private=...`

用该会话 `POST /api/AccountStrict/GetCustProfile` → `200 / 1261B / ec0`，`userName` / `custId` 与自控账号一致 ⇒ 会话真实可用。

# 步骤 2 —— 频控矩阵（决定性）

对**同一 authToken** 连续 12 发错误码：
`000000 / 111111 / 123456 / 999999 / 654321 / 000001 / 100000 / 222222 / 333333 / 444444 / 555555 / 888888`

每发：`200 / 173B / errorCode 109 / message "2fa verify failed" / data:null / 0 个 Set-Cookie`
逐发耗时 1.88 / 2.51 / 1.89 / 3.51 / 2.43 / 2.31 / 2.37 / 2.07 / 2.31 / 2.33 / 3.24 秒（无递增退避）
全程无 429、无 Retry-After、无 `loginErrorCount`、无锁定码、无 CAPTCHA。

# 步骤 3 —— 14 次失败后仍可成功（排除隐性锁定）

- 第 13 发：跨种子 secret 算出的 `otp=195842` → `200/173B/ec109`（跨种子码不被接受，该维阴性）
- 第 14 发：随机 6 位 `580431`（当窗真值 873701）→ `200/173B/ec109`
- 第 15 发：正确 `otp=873701` → `200/154B / ec0` + `.EA.Public + .EA.Private`；`GetCustProfile` → ec0

⇒ 14 次错误 OTP 未产生任何锁定、计数封顶或冷却。

# 步骤 4 —— authToken 语义：可复用、失败后不失效不轮换

用**第一阶段已成功消费过**的 `authToken`（约 2 分钟前）配新窗口正确码：
→ `200 / 154B / ec0`，**再次下发一套全新 `.EA.Public + .EA.Private`**
⇒ `authToken` 既不会在成功后作废，也不会因连续错误码被服务端失效/轮换；`SignInV2` 重投会发新 token，但旧 token 平行有效。

# 判据速查

| 项 | 错误档 | 正确档 |
|---|---|---|
| HTTP / 体积 | 200 / 173B | 200 / 154B |
| errorCode | 109「2fa verify failed」 | 0 |
| data | null | 会话 + Set-Cookie `.EA.Public`/`.EA.Private` |
| Set-Cookie | 0 个 | 2 个 |
| 会话可用性 | — | GetCustProfile ec0 |

# 失败原因对照

| 现象 | 原因 |
|---|---|
| `errorCode 114` / 401 | PerimeterX 挑战门，或 Cookie 手拼错误（必须用 `-c/-b` cookie jar，不要手拼 Set-Cookie） |
| `ec107` 但不返回 authToken | 口令错，或该账号未启用 2FA |
| OTP 恒 `ec109` | 本机时钟偏移超过容错窗口 / secret 错 / 用了跨种子码 |
| `301 → 12bet.uk` | 出口地域伪影，换出口（本例走 Tor CA 出口） |
| 出现 429 / 锁定 / Retry-After | 该站已加频控，本条结论不适用 |

# 影响与边界（如实）

- 已坐实：6 位 TOTP 校验端点无尝试次数限制、无失败计数、无锁定、无退避；持 `authToken` 者可无限次重投；`authToken` 可复用（一次性挑战令牌这层防线也被削掉）。
- 定 medium 未定 high：TOTP 30s 轮换，串行 2.8s/发时单发命中率约 1e-6，单窗口穷举需极高并发；本轮**未测并发吞吐**，因此不声称「已可实际爆破他人 2FA」，只认定「防护缺失可确定性复现」。
- 定 medium 未定 low：同站同类缺陷（口令重置链 `ReSetPwdVerifyOTPV2` 无频控，见 kb#29200）已按 medium 立基线；本条端点、凭据类型（登录第二因子 vs 重置口令 OTP）与影响面（可直接换出完整 `.EA` 会话）均不同，且 authToken 可复用额外削弱一层。
- 红线：仅使用自控账号与自建 TOTP secret，未碰他人账号、未提交任何真实凭据。

# 修复建议

1. 2FA OTP 校验按「账号 + authToken」维度做失败计数与锁定（与口令维共用或独立均可），失败 3~5 次即作废 authToken 并要求重新走口令；
2. `authToken` 服务端一次性消费（成功后立即失效）并设短 TTL；
3. 对 2FA 校验端点加 IP / 设备维限速。

# 与既有条目的边界（不得合并）

- kb#29200：`POST /api/Site/ReSetPwdVerifyOTPV2`（重置口令链的 OTP），不同端点、不同凭据类型。
- 本条：`POST /api/Site/SignInTwoFactorAuth` 的**登录第二因子 OTP 零频控 + authToken 可复用**。