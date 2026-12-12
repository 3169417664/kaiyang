# WG-lobby /hall/api err_code=41009110 闸：Host 头即钥匙

> 本条目 = task#164 / finding_id=1178 的正式落库（合并刷新），并记载同族跨租户复现：
> siteCode=1386 @ 157.185.143.96（本条）与 siteCode=1565（kb#772 同一读口的完整 python 脚本，不重复）。

## 三档门位速查（HTTP 全是 200，别被状态码骗）
| 档 | 字节 | err_code | 文案 | 含义 / 解法 |
|---|---|---|---|---|
| A | 107B | 41009110 (code 9110) | "Access Restricted(error: <16hex>)" | **vhost 路由拒绝**：siteCode 在此 Host 上不被服务 → 换 Host 为真实 api 域名 |
| B | 125B | 41000 (code 0) | "Failed to obtain server, please try again" | siteCode 缺失 / 错误 / 租户不存在 |
| C | 145B(英) / 128B(中) | 410099 | "current device has been logged out" | kb#588 设备闸 → 加 currency 头 |
| D | 9B text/plain | — | "Not Found" | action 在网关未挂载 |
| E | 172B | 119990010 等 | (加密错误信封) | 参数值域错（如把渠道 ID 当 useType） |
| F | 大文档 | — | code:1 | 已通 |

## 41009110 不是身份校验（逐维否证，全部无效）
- currency 删 / CNY / USD → 41009110
- siteCode 132 / 1386 / 1565 → 41009110（裸 IP Host 下全部一样，说明此档发生在 siteCode 求值之前）
- platformType 5/1/2/3、token 有无、x-data-mode、Web-Version → 41009110
- POST + body {} / GET → 41009110
- 加 domain 头 → 41009110
- **换 Host → code:1**

## 真实 vhost 域名从哪来
1. 浏览器运行时抓包最可靠：注入 fetch/XHR 包装器（browser_run_code_unsafe），navigate SPA 后读首屏自动发出的 `/hall/api/*` 请求的 host。
2. `window.LOBBY_SITE_CONFIG` 有 39 键（含 ossName/ossType/siteCode/INJECT_DATA）但**不含 API 域字段**，别在这上面耗时间。
3. 本站实证：146.103.79.17 SPA → `a13g05s9.gbhhdjsym071508.cc`，该 Host 打 157.185.143.96 直接解锁全部 /hall/api 族。

## 解锁后能拿到什么（siteCode 1386 实证）
- `GET /hall/api/gohal/getSysInfo?siteCode=1386&os_type=4` → 200/7674B（md5=6a2c71c79692dee67f5685d3544b4665），**130 个顶层键**，头 `x-env-go-biz-gohal-server: 0`：
  - `securityVerify = {securityLoginPass:0, securityWithdrawPass:0, securityPassQuestion:0, securityGoogle:0, securityEmail:0, securityPhone:1, firstWithdrawPasswdSet:1, securityPass:0, securityAssetMemberVerification:1}`
  - `kyc = {regKycSwitch:0, pcKycSwitch:0, withdrawKycSwitch:0, provider:null}`
  - `geetest_captcha_id = {login:<32hex>, register:<同 login>, recharge:<32hex>, feedback:<同 recharge>, focommand execution validation_geetest:<同 recharge>}`
  - `geetestDeviceAppId` / `geetestDeviceAndroidAppId` / `geetestDeviceIOSAppId`
  - `fingerprintJS.publicKey`、`loginRegister.{passwordDefaultPlainText:0, tempAccountAutoGenPassword:1, regTempAccountAfterSecs:40, inviteCode:1, realName:2, cpf:0}`
  - `largeAmountRange:{CNY:30000}`、`register_validate_mode` / `login_validate_mode` / `pinTypeMap` / `site_status` / `tryCurrency`
  - ⇒ 提现链路前置门状态可直接读出：**securityWithdrawPass=0 + withdrawKycSwitch=0**（另有 securityGoogle=0 / securityEmail=0）
- `GET /hall/api/lobby/finance/getPayFieldOss?useType=100|200|300|400` → 见下表，468 渠道 / 534 字段
- `GET /hall/api/lobby/injectedDataConfig` → 19929B，含 `siteInfo.currencyInfos[].{usdtRateStr, siteRate, gameRate}` 汇率三元组
- `GET /hall/api/lobby/webapi/optimizationV2/site/config` → 9886B，`engageLabWebPush` 为空串（本租户不下发推送密钥）

## finance 四域密文/明文实测（siteCode 1386，finding#1178）
| useType | 域 | 密文 | 明文 | 渠道 / 字段 | dbField 主要取值 |
|---|---|---|---|---|---|
| 100 | OnlineRecharge 在线充值 | 262144B（恰好 256KiB，非截断）md5=2ac7a71144a1b381a824775fcd58b47b | 188584B | 198 / 199 | payAccount, realName, walletPsw（文案「请输入付款人钱包地址 / 请输入钱包支付密码 / 请输入真实姓名」） |
| 200 | TransferReceiving 转账收款 | 195416B md5=eabdaff0beb38a1f9956e1c8e6b9ed0e | 138844B | 121 / 149 | account, accountType, bankBranch, bankCode, realName |
| 300 | TransferRecharge 转账充值 | 21504B md5=df43189c330182dbc113cc7cfc0b60df | 15212B | 12 / 16 | payAccount, payRemark, realName |
| 400 | Withdrawal 提现 | 219820B md5=91abd3125b9a6739994cf604f9cc145b | 155811B | 137 / 170 | account, accountType, bankBranch, bankCode, paymentQrCode, realName |

四发响应头均带 `X-Env-Backcenter-Biz-Finance: 0` + `x-env-go-biz-finance-center-internal: 0`（真进 finance 微服务）。
单条渠道 DTO 形态：`{"<useTypeId>":{"wayUseTypeCode":"173","fields":[{"fieldId":..,"fieldName":"银行卡号","dbField":"account","regExpressions":"^\\d{1,50}$","lengthMin":1,"lengthMax":50,"inputNeed":1,"inputShowMsg":"请填写银行卡号","payWayId":7205759403792853625}]}}`

## 租户-域名绑定判据
| 请求 | 响应 |
|---|---|
| real Host + siteCode 1386 (header 或 query) | 200 code:1 |
| real Host + siteCode 132 | 200/107B **41009110**（存在但此 vhost 不服务） |
| real Host + siteCode 9999 | 200/125B 41000（租户不存在） |
| real Host + 无 siteCode | 200/125B 41000 |
⇒ 41009110 = 「存在但无权/未绑定」，41000 = 「取不到/不存在」。两档语义不同，别混判。

## 阴性对照（必做）
- 同 Host 打 `/hall/api/lobby/finance/qaRndAct53201` → **404 / 172B md5=5558af6655124ca0ac41d6cc83ec169c**（加密错误信封），与 code:1 大文档字节级分离 → 排除网关通配 200。
- 同 Host + 随机 action 在 member 族 → 404 / 9B "Not Found"（未挂载）。

## 请求留痕头（判定"是否真进微服务"）
- `x-saas-server-id: b58c75bf9-<5字符>|<32hex>`（网关实例）
- `x-trace-id: <16hex>`，与响应体内 `(error: <16hex>)` 同值
- `access-control-expose-headers: X-Trace-ID, newjwt, token`（业务层才有，可作「已过路由层」辅助判据）
- `x-req-id: ..._PS-SIN-...`（网宿边缘标识，需 `--noproxy '*'` 直连）

## 失败时的常见原因
1. **不换 Host**：无论怎么调 currency/siteCode/token/设备头都停在 107B/41009110，易误判「网关有身份校验/被墙」。
2. **走代理**：环境代理会把直连请求变成 http=000 或被改写 → 一律 `--noproxy '*'` / `trust_env=False`。
3. **token 填随机假值**：同族网关设备校验会拦在业务层之前（非 x-env-* 错误体）；匿名场景用 getSysInfo 现取的静态游客值（仅用于派生解密密钥，不是身份凭据）。
4. **用主站前端域名打 /hall/api**：SPA 404/310B 假阴性，必须用 api_domain。
5. **解密 padding**：只做 PKCS7 会在 ZeroPadding 响应上抛异常；PKCS7 → rstrip(\x00) 依次尝试并校验首字符 `{`/`[`。
6. **把 262144B 当异常**：useType=100 密文恰为 256KiB，明文仍完整；若 JSON 截断重打一次，不要按半截文档统计渠道数。

## 影响与边界（如实声明）
- ① 认证前置门缺失：零账号零会话即被 gohal / finance-center 受理并返回 code:1 真实业务文档。
- ② 敏感设计信息全量泄露：dbField（数据库字段名）、regExpressions（服务端正则可接受值域）、lengthMin/Max、inputNeed、错误文案、payWayId/wayUseTypeCode（渠道类型枚举真值）；以及 130 项资金风控开关真值（提现二次验证/Google 验证/KYC 全关）。
- ③ 可组合性：为绑卡/提现 DTO 构造提供权威字典，直接消减键名与正则的猜测成本。
- ④ 边界：返回的是渠道配置契约与站点配置，不含任何用户个人数据、卡号、余额或订单；未取得会话/权限，未做任何写操作 → medium。

## 同族/相关条目
- kb#772 `hall-lobby-finance-getpayfieldoss-zerocred-channel-field-con`：**同一读口的完整版**（siteCode 1565，含可直接跑的 python 脚本、三档基线、字段样例表）。本条不重复其内容，只记 siteCode=1386 实例与 Host 闸。
- kb#588：currency 单变量解 410099 设备闸的 getSysInfo 历史条目。
- kb#571：同族 `finance/certify/getUserWithdrawAccountRules` 读口（siteCode 1932）。