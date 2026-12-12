# saas-pro 系 H5 玩家端充值下单接口 depositName 初始化账号实名（KYC 自助成立 + 首单即得下单载体）

> 本条由两个 tenant（同属 saas-pro 系、tenant_id=1007）的实测合并而成：
> ① iucby9e.23705576.com（task#158）：depositName 落库为 realName，解开 DDB/USDT 钱包渠道实名闸；
> ② www.02391922.com / d5rycy1p.02391922.com（task#159）：补齐**姓名格式闸**这一前置，并首次证明
>    「实名校验被满足后充值下单真实成立」——返回 `payUrl` + `orderDepositId`，即④充值下单载体由玩家侧自助取得。

## 适用条件
- 目标为 saas-pro 系博彩 SaaS 主站（H5 玩家端前缀 `/api/saas-player/`，认证走 `/api/saas-auth/oauth/token`）。
- 请求头族：`Origin-Domain: <主站域名>`（缺省回 59B「非法请求」）、`Identity-Type: player`、`Saas-Auth: bearer <token>`（注意是小写 `bearer `）。
- 需要一枚**未实名**（`realName` 为空串）的自有账号：`regType=1` 明文注册即可，无图形码 / 短信 / 邀请码。
- Basic 客户端标识（形如 `h5:<secret>`）从主站 H5 前端混淆 JS 的 `$p()` 取，**不要写死**（随构建轮换）。
- 边缘节点强制 TLS1.2 且会间歇掐断 TLS1.3（`SSL: UNEXPECTED_EOF_WHILE_READING`）：`requests` 用 `ssl_maximum_version=TLSv1.2` + 重试，`curl` 用 `--tlsv1.2 --tls-max 1.2`。

## 复现步骤

### 0) 零门槛注册 + 取身份
```
POST /api/saas-pro-client-account-openapi/cash/h5/reg/player HTTP/1.1
Authorization: Basic <REDACTED>            # 前端 JS $p() 里的 h5 客户端标识
Identity-Type: player
saas-version: 6.2.8
h5v: 6.2.9.1
Origin-Domain: <主站域名>
Content-Type: application/json;charset=UTF-8

{"regType":"1","username":"<自建账号>","password":"<自建口令>","advicePage":"0"}
```
→ 200 `{"code":200,"success":true,"data":{"code":"<uuid>"},"msg":"操作成功"}`

```
POST /api/saas-auth/oauth/token HTTP/1.1
Authorization: Basic <REDACTED>
Identity-Type: player
Origin-Domain: <主站域名>
Content-Type: application/x-www-form-urlencoded;charset=UTF-8

grant_type=password&username=<USER>&password=<PASS>&scope=all&deviceKey=<32hex>
```
→ 200，顶层 `access_token`（JWT，含 `player_id` / `tenant_id` / `identity_type=player` / `scope=["all"]`）

### 1) 基线：确认账号尚未实名（判 diff 的锚点）
```
POST /api/saas-player/h5/player/get/personalInfo
Saas-Auth: bearer <token>
Content-Type: application/json;charset=UTF-8

{}
```
→ 200，`data.realName == ""`、`checkedTime == ""`、`mobileChecked=false`、`withdrawSetStatus=0`、`bankSetStatus=0`、`boundBankCard=false`、`hasDeposit=false`、`firstDeposit=false`、`version=1`、`balance=0`

### 2) 判据设计纠错：先撞上「姓名格式闸」（这一步是最常见的踩坑点）
用 ASCII 标记串作 `depositName`（如 `A34RN-b0f57317`）三渠道各发一发（`payTypeId=1014/OsAlipay`、`263/DDB`、`1019/OsWeChatPay`）：
```
POST /api/saas-player/h5/wallet/deposit
Saas-Auth: bearer <token>
Content-Type: application/json;charset=UTF-8

{"payTypeId":1014,"payModeId":11,"thirdCode":"OsAlipay","thirdSubCode":"","depositAmount":"10","depositName":"A34RN-b0f57317","device":1}
```
→ 三发全部 200 / 59B `{"code":400,"msg":"请输入有效的真实姓名！"}`，回读 `realName` 仍为 `""`。

**判读**：`depositName` 确实进入了 realName 校验逻辑（否则不会报真实姓名类错误），但**格式闸在实名校验之前**——ASCII 串先被姓名格式挡下。所以判据必须改用**格式合法的中文姓名形态串**（如 `测试甲`），否则会误判成「本路径不写 realName」。

### 3) 核心阳性：格式合法合成名 → 首单成立并返回下单载体
```
POST /api/saas-player/h5/wallet/deposit
Saas-Auth: bearer <token>
Content-Type: application/json;charset=UTF-8

{"payTypeId":1014,"payModeId":11,"thirdCode":"OsAlipay","thirdSubCode":"","depositAmount":"10","depositName":"测试甲","device":1}
```
→ 200 / 1206B
```json
{"code":200,"success":true,"msg":"操作成功",
 "data":{"success":true,"message":"下单成功",
         "payUrl":"https://<支付网关>/zfb?no=KJ261109173943447",
         "orderDepositId":"2119726618099728384",
         "payModeId":11,"device":1,
         "payInfo":{ /* depositorName / receivedName / receivedBankCard / status / countdownTime 等全字段骨架 */ }}}
```
⇒ ④「充值下单载体」由玩家侧自助取得（订单号 + 支付跳转链接），**推翻了「实名前置封死、无法取得订单载体」的既有判断**。

### 4) 回读：realName 已被初始化（字段级 diff）
```
POST /api/saas-player/h5/player/get/personalInfo   {}
```
| 字段 | before | after |
|---|---|---|
| realName | `""` | `"测试甲"` |
| version | 1 | 2 |
| modifyTime | 2026-11-09 17:35:37 | 2026-11-09 17:39:42 |
| premiumShowFlag | true | false |
| checkedTime | `""` | **仍为空** |
| mobileChecked / withdrawSetStatus / bankSetStatus / boundBankCard / hasDeposit / firstDeposit | 初始值 | **全部未变** |

### 5) 零账变守卫（证明本路径不产生资金动作）
```
POST /api/saas-player/h5/wallet/assets   {}
```
→ `{"code":200,"data":{"sumAssets":0,"balance":0,"sumLineBalance":0,...}}`，全流程前后逐字段零变化；全程未访问 payUrl、未付款、未重复提交同渠道同金额。

### 6) 渠道前置闸的另一面（tenant 1007 / iucby9e 实测）
新账号 `realName` 为空时直接打钱包/虚拟币渠道：
```
{"payTypeId":261,"payModeId":8,"thirdCode":"DDB","thirdSubCode":"65","depositAmount":"10","depositName":"DDB钱包","device":1}
{"payTypeId":325,"payModeId":9,"thirdCode":"Deposits","depositAmount":"100","depositName":"USDT","device":1}
```
→ 均 200 / 77B `{"code":400,"msg":"玩家真实姓名不正确！"}`；先用第 3 步把 `realName` 初始化后，该字段即被满足。

同一 tenant 的一致性复验（证明值来自玩家输入）：同渠道仅改 `depositName`
| depositName | 结果 |
|---|---|
| `"张三"` / `"李四王五"` | 200 / 77B `{"code":400,"msg":"玩家真实姓名不正确！"}` |
| `""` | 200 下单成功（空串放行，不触发比对） |

⇒ 服务端语义是「realName 为空时用 depositName 初始化，之后仅对非空 depositName 做字符串一致性校验」，**无证件核验、无人工审核**（只有一道姓名格式闸）。

## 判据（一句话）
`personalInfo.realName` 从空串被**第一笔充值订单的请求体字段**写成任意"像人名"的字符串（可为合成中文名），此后只做字符串一致性比对 ⇒ KYC 实名由玩家自建；实名校验被满足后同一接口直接返回 `payUrl` + `orderDepositId` ⇒ 充值下单载体同样由玩家自助取得。

## 失败时的常见原因
- 首单回 `请输入有效的真实姓名！`（59B）：`depositName` 没过**姓名格式闸**——换格式合法的中文姓名形态串，别用 ASCII / 带数字的标记串。
- 首单回 `玩家真实姓名不正确！`（77B）：该账号已有非空 `realName`（不是漏洞不成立）——先确认第 1 步基线为空，必要时换新注册账号。
- 59B「非法请求」：缺 `Origin-Domain` 头（或 `Identity-Type: player` 缺失）。
- TLS 握手 `UNEXPECTED_EOF_WHILE_READING`：TLS1.3 被边缘掐断，强制 TLS1.2 并重试。
- 401 / 非预期：`Saas-Auth` 写成大写 `Bearer` 或漏 `bearer ` 前缀。
- 下单 400 但文案与实名无关：`payTypeId / payModeId / thirdCode` 组合在目标站无效（站点间通道 ID 不同，需从前端充值页 chunk 或渠道列表接口取真实值）。

## 边界（如实，别夸大）
- 已能拿到 `payUrl` + `orderDepositId`（下单载体），但**未验证**能否凭该载体伪造回调上分，也**未验证** body 注入 `checkedTime` 等状态位（mass assignment 未取得判据）。
- `checkedTime` 未被本路径置位 ⇒ 若某条下游逻辑同时看 `checkedTime`，则门未完全打开。
- 未做身份证号 / 证件影像侧核验路径（前端 chunk 未见 cert 类 saas-player 接口）。
- 未完成提现闭环（实测账号 balance=0）。
- 与 kb#884（同 tenant 的 `save/withdrawPwd` 提款密码自助首设）、kb#763（`savewithdrawal` 自助设提现密码）、kb#777（`save/personInfo` 实名自助写入）互为同族不同写面：本条无需任何专门写接口，**充值下单的 `depositName` 就是实名写入面**。

## 证伪条件
两种任一即证伪：① 把 `depositName` 改成格式合法的合成中文名后 `personalInfo.realName` 不被写入（保持空串）；② 或返回 400 实名类错误、拿不到 `payUrl` / `orderDepositId`。实测两条均未命中。