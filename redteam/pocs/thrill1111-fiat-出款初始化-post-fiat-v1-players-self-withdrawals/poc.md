# thrill1111 fiat 出款 init 金额语义零校验 + tips decimals 客户端全权信任

目标：`https://api.thrill1111.com`（thrill1111.com，io.paradym 白标，Fastly 前置）
关联：Fastly 缓存串读证否另见 KB `fastly-url-cache-authz-leak-negative-cookie-channel`（7170）；tips 无限挂单见 5791；tips 账户类型/decimals 闸门见 7179；出款链路契约见 5181/5187。

## 一、fiat 出款初始化：amount 零校验（本条目新增点）

端点：`POST /fiat/v1/players/self/withdrawals`

实测（自号重登 JWT，cookie-only，2026-11-14，请求间隔≥3.3s）：

```
[201] {"amount":0,"currency":"USD"}                          → {"id":"01a1dae5-1eb2-7d32-a26b-7ee629b4d75f"}
[201] {"amount":0.5,"currency":"USD"}                        → {"id":"01a1dae5-2c3d-7399-aa27-044cfdc6f53c"}
[201] {"amount":"100","currency":"USD"}                      → {"id":"01a1dae5-39c7-7b71-8b-a995c12ab0c6"}   # 字符串 coercion
[201] {"amount":999999999999999999999,"currency":"USD"}      → {"id":"01a1dae5-475d-7511-af-207c9af15f6b"}  # 1e20 无上限
[201] {"amount":100,"currency":"USD"}                        → {"id":"01a1dae5-1124-7f22-88a5-a6104c929b0b"}  # 基线
[400] {"amount":100,"currency":"NOTACOIN"}                   → 币种白名单 + "Wallet does not exist for 01a1d9ef-...-b896 NOTACOIN"
[400] {"amount":100,"currency":"EUR"}                        → request_body_not_valid "Wallet does not exist for <publicId> EUR"
[405] GET /fiat/v1/players/self/withdrawals 与 /{id}         → "Method 'GET' is not supported."
```

结论：
- fiat 出款 DTO 的 amount 为数值型，且**无 @Min/@Max/@Digits/@Pattern 任何金额约束**；0、非整浮点、字符串、1e20 巨值全部 201 挂单。
- 唯一校验链 = 法币白名单（18 币种：ARS EUR COP CAD MYR USD INR VND XOF EGP BDT PLN NGN IDR KES PEN PHP TRY）→ 钱包存在性 → 挂单；**amount 不参与任何校验**。
- 错误响应同时回显玩家 publicId（信息泄露，复证既有观察）。
- 挂单后无 GET 读接口（405），金额无法回读核验；后续 Praxis cashier 步受 KYC level1 + 余额闸门阻断。
- 与 tips 的校验强度严重不对称：tips 是 String + `^[0-9]*$` + 12 位整数 + 最低额 0.10。

## 二、tips decimals 客户端全权信任（跨币种复证 + 新情报）

```
[201] {"cryptoAmount":{"value":"1000000","decimals":6,"currency":"BTC"},"players":["<自号>"]}
      → {"cryptoAmount":{"currency":"BTC","decimals":18,"value":"1000000000000000000"},"id":"b0d46af1-...","status":"CREATED"}
[400] {"value":"1000000","decimals":8,"currency":"USDT"} → tips_min_amount "Tips amount must be greater than 0.10"
[400] {"decimals":-6,...}                                → method_argument_not_valid "cryptoAmount.decimals: must be greater than or equal to 0"
[201] {"value":"999999999999","decimals":0,"currency":"USDT"} → 归一化存储 999999999999000000000000000000（1e30，31 位）
```

结论：
- 服务端不校验「声明 decimals vs 币种真实精度」：BTC 真实精度 8，声明 6 → raw 1000000 被当作 1 BTC，归一化存 1e18。同一 raw value 的名义额可任意放大/缩小。
- 最低额检查作用于**按声明换算后的名义额**，tips 最低名义额 = 0.10（新情报）。
- 12 位整数上限仅作用于输入 value 字符串，归一化存储后无精度上限（1e30 可存）。

## 三、资金影响与边界（诚实记录）

全程余额基线/终态对照 USDT/BTC/USD/ETH 均 0E-18，**零移动**，未产生任何到账：
- tips 确认步在 0 余额 + PLAYER 账户类型下被 insufficient_funds / NOT_ENOUGH_MONEY 挡死（KB 7179）。
- fiat 挂单后续 Praxis cashier 步被 KYC level 1 + 余额闸门挡（KB 5187/5181）。
本条目只证明「金额/精度语义校验缺失」，属脏数据/业务逻辑面，不直接变现。

## 四、Fastly 缓存串读（复核结论，详见 KB 7170）

带 Bearer 连发 2 次 `/v1/wallets?fiatCurrency=USD`、`/v1/transactions/withdrawals`、`/referral/v1/players/self/accounts/referrals` 全部 200 + `x-cache: MISS`、无 Cache-Control/Age；同 URL 立即匿名（仅 visitor-id）→ 一律 403 `token_not_found_in_request`、`x-cache: MISS`。认证响应未进 Fastly 缓存，跨用户串读不成立。
证伪条件：若任一 self-scope 端点匿名请求返回 `x-cache: HIT` 且响应体含他人私有数据，本证否作废，需立即重测。

## 五、复现前置

- 任意登录玩家 JWT（`POST /v2/auth/login` → Set-Cookie token=JWT；API 无 Authorization 时回退读 token cookie，测匿名须显式置空 Cookie）。
- curl_cffi `impersonate=chrome131`，`trust_env=False`；先 `GET https://thrill1111.com/` 收 `thrill-visitor-id` 同罐预热；请求间隔≥3.3s，避免触发限流/冻结。