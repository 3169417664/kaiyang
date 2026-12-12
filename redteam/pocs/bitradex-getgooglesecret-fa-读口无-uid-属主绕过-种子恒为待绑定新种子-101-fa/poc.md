## 结论

1) **无 uid 属主绕过**：`GET /v1/user/getGoogleSecret`、`GET /v1/user/fa` 带 `user-id`（及 `account-id`）头 →
   恒 `{"code":499,"msg":"Illegal request."}`（自身 uid 与任意他人 uid 一样）。
   query 形式 `?id=` / `?userId=` / `?user-id=` 被服务端忽略：用 `99999999999`（不存在）仍 `code:0`；
   `getSecurityLevel?user-id=99999999999` 返回 `data.userId=<token 用户>`；
   `fa/user-items?user-id=99999999999` 返回该 token 用户自己的配置。⇒ 身份只认 Bearer token。

2) **拿到种子也没用**：`getGoogleSecret` 每次调用返回一枚**轮换的待绑定新种子**，不是当前生效种子。
   对 GA 已启用（googleAuth=1）账户，用新种子打 `getFaResult?faBizType=101` 恒 1306；
   同一账户用已知生效种子同刻可 code:0 出 faResultId（700 实测对照）。

3) **101-fa 因子逐号不同**：`getFaCheckItem?faBizType=101` 的 `data.faItems`
   - 80238074942: `[{"msgType":"WALLET_2002","validateItemType":0}]` → 要绑定邮箱码（任何 GA 码都回 1304）
   - 80171921564 / 69103617659 / 75109246997 / 77718463126: `[{"validateItemType":2}]` → 纯 GA
   691 用自有种子 PL7PCNEEW4BBLZ3V 实测 code:0（faResultId 0296b1bf07da48c9b4019495652a1fc2）。

## 复现

```python
# 头：Authorization: Bearer <token>, check_agent: app_traffic, device: app,
#     lang: en-US, client-lang: en-US, UA: okhttp/4.9.3 ；直连 app.bitradex.mobi（不走代理）
GET /v1/user/getGoogleSecret                                -> code:0, data.googleSecretKey（每次轮换）
GET /v1/user/getGoogleSecret  + user-id: <任意 uid>          -> code:499
GET /v1/user/getGoogleSecret?userId=99999999999             -> code:0（参数被忽略）
GET /v1/user/fa/item/getSecurityLevel?user-id=99999999999   -> data.userId = token 用户
GET /v1/user/fa/getFaCheckItem?faBizType=101                -> data.faItems 与 data.faCheckId
# HOTP(SHA1,30s)=base32decode(seed), counter=floor(ServerDate/30)+off(0/-1/+1)
GET /v1/user/fa/getFaResult?faCheckId=<id>&faBizType=101&googleCode=<code>
#   已知生效种子 -> code:0 / getGoogleSecret 新种子 -> 1306
```

## 判据 / 证伪条件

命中「header 499 + query 被忽略 + 新种子 1306」即判死。
若出现任一 uid 头能 code:0 且返回**与 token 用户不同**的种子，或新种子能在 101-fa 拿到 faResultId，则本结论推翻。