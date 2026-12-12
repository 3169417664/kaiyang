# saas-pro 系博彩 H5 玩家端：提现密码（资金下发第二因子）可由玩家完全自建

> 本条目已合并两个租户实例：
> - 实例 A：`iucby9e.23705576.com`（task#158 / finding_id=745）
> - 实例 B：`v9bhj97.59563265.com`（task#148 / finding_id=993）
> 两实例机制一致，差异在场景号与部分判据口径，见文末「实例差异」。

## 一句话结论
`POST /api/saas-player/h5/player/get/check/savewithdrawal/info` 只校验「验证码是真码」+「未被消费」+「5 分钟内」+「**条件式**邮箱归属」，不校验任何 KYC/实名/手机/绑卡前置。而验证码本身就发给玩家完全自控的第三方临时邮箱（mail.tm），平台侧无图形码/滑块/二次校验。设密成功后 `trade-pwd/check` 的 `passwordVer` 由 `false` 翻 `true`，提现链的密码前置门对全体验证者账号失效。

## 前置条件
1. **一枚免费自注册账号**（无邀请码/无审核/无实名）：
   `POST /api/saas-pro-client-account-openapi/cash/h5/reg/player`
   `{"regType":"1","username":"<4-8 位、首位字母>","password":"<md5(\"W$!\"+明文+\"*&g@5\")>","advicePage":"0","deviceKey":"<任意>"}` → 200
   注意部分租户 password 字段直接收 md5 摘要而非明文，先看前端 `$p()` 实现。
2. **取 token**：`POST /api/saas-auth/oauth/token`（form）
   `grant_type=pin_code&code=<pin>&scope=all&deviceKey=<dev>`
   （或 `grant_type=password&username=&password=`）
   Header `Authorization: Basic <base64(h5:<secret>)>`（客户端标识从主站 H5 混淆 JS 的 `$p()` 取，**不要写死**）
3. **自建邮箱**：`POST https://api.mail.tm/accounts {"address":"<随机>@<mail.tm 可用域>","password":"..."}` → 201；`POST https://api.mail.tm/token` 取 `mtok`，`GET https://api.mail.tm/messages` 收码
4. 所有 `saas-player` 请求必带：`Saas-Auth: bearer <token>`（**小写 bearer**）、`Authorization: bearer <token>`、`Origin-Domain: <TARGET_HOST>`、`Identity-Type: player`、`Content-Type: application/json;charset=UTF-8`
5. 边缘强制 TLS1.2（TLS1.3 会被间歇掐断 `UNEXPECTED_EOF_WHILE_READING`）：requests 用 `ssl_maximum_version=TLSv1.2` + 对 EOF 重试一次；curl 用 `--tlsv1.2 --tls-max 1.2`
6. 请求节奏 ≥3.5s，部分租户对同 IP 高频发码会退化

## 复现步骤（三条路径任选其一）

### 路径 0：基线（必做，判定账号处于哪种归属状态）
```http
POST /api/saas-player/h5/player/get/personalInfo  {}
→ data.email / realName / mobile 是否为空串、withdrawSetStatus 是否 0

POST /api/saas-player/player/upgrade/trade-pwd/check {"password":"000000"}
→ {"code":200,"success":true,"data":{"toUpgrade":true,"passwordVer":false}}
```

### 路径 A：先绑邮箱再设密（场景号按租户不同，先按 3 试）
```http
# 1) 发绑定邮箱验证码
POST /api/saas-player/h5/player/get/send-email-code
{"email":"<新箱>@<域>","sceneId":"3","opFlag":"3","advicePage":"0","type":"2"}
→ 200 {"code":200,"success":true,"data":2,"msg":"操作成功"}   # data=2 = 真实投递（data=1 是去重，未投递）
#   mail.tm 2~5s 内收到 6 位码

# 2) 绑定邮箱
POST /api/saas-player/h5/player/save/person-email
{"email":"<同一箱>@<域>","emailChecked":true,"verifyCode":"<真码>"}
→ 200 {"code":200,"msg":"操作成功"}；回读 personalInfo.email 已落库

# 3) 同一箱再发设密码验证码
POST /api/saas-player/h5/player/get/send-email-code
{"email":"<同一箱>@<域>","sceneId":"29","opFlag":"29","advicePage":"0","emailChecked":true}
→ 200 data=2；收新码

# 4) 设提现密码（<5 分钟内原子提交）
POST /api/saas-player/h5/player/get/check/savewithdrawal/info
{"type":"2","email":"<同一箱>@<域>","verifyCode":"<29 场景真码>",
 "opFlag":"29","opFlag1":"29","emailChecked":true,"isChecked":true,"isReset":false,
 "withdrawalPwdMap":{"newWithdrawPwd":"<摘要>","confirmedPwd":"<同摘要>"}}
→ 200 len≈61 {"code":200,"success":true,"data":{},"msg":"保存成功！"}

# 5) 决定性复核（唯一可信判据）
POST /api/saas-player/player/upgrade/trade-pwd/check {"password":"<摘要>"}
→ 200 {"data":{"toUpgrade":false,"passwordVer":true}}
```
摘要算法（前端可见，可离线算）：`md5("W$!" + 明文 + "*&g@5")`，32 位小写十六进制。

### 路径 B：账号完全无绑定邮箱（更短，且证明归属校验是条件式的）
跳过绑箱，直接用**另一个全新箱**发 29 场景码 → 直接 `savewithdrawal/info` → 保存成功、`passwordVer=true`。

### 路径 C：一步带码设密（实例 B 实测最简形态）
```http
POST /api/saas-player/h5/player/get/send-email-code
{"email":"<新箱>@<域>","opFlag":"29","sceneId":"29","advicePage":"0","emailChecked":true}
Headers: + X-Forwarded-For: <新鲜随机 IP>
→ 200 {"code":200,"success":true,"data":2,"msg":"操作成功"}

POST /api/saas-player/h5/player/get/check/savewithdrawal/info
{"type":"2","email":"<该箱>@<域>","verifyCode":"<真码>","isChecked":true,"isReset":false,
 "withdrawalPwdMap":{"newWithdrawPwd":"<摘要>","confirmedPwd":"<同摘要>"}}
→ 200 len≈61 {"code":200,"success":true,"data":{},"msg":"保存成功！"}
```

## 判据 / 机理（本轮核心）
| 账号状态 | 提交的码来源 | 结果 |
|---|---|---|
| 已绑 E1 | E1 的真码 | 保存成功 |
| 已绑 E1 | 其它箱的码 / 假码 000000 | 400「验证码无效或者不正确！」 |
| **完全未绑任何邮箱** | **任意新箱的真码** | **保存成功** |
| 任意 | 已消费过的码 | 400「验证码无效或者不正确！」 |

⇒ 服务端只在「账号存在已绑定邮箱」时要求码来源与该箱一致；「账号完全无绑定邮箱」时**不做归属比对直接放行**。这解释了历史上多轮 400 的真实原因（是账号状态差异，不是随机性）。一码一用成立（阴性对照），故成功确由真码驱动，排除「任意值放行」的假阳性。

### 判据口径修正（实例 B 新增，非常重要）
- **`passwordVer` 写入非即时**：设密成功后**立刻**回读可能仍是 `false`，等一次往返后即翻 `true`。单次立即回读会得到**假阴性**，务必 `personalInfo.withdrawSetStatus` + `trade-pwd/check` 两点交叉确认，并重试一次。
- **`passwordVer=true` 只表示「已设密」，不是口令正确性 oracle**：设密成功后用 `md5("WRONG!...")`、`md5("000000")` 查询同样返回 `{"toUpgrade":false,"passwordVer":true}`。别把「错误口令也 true」误判成绕过口令校验。
- **落库双维度确证**：`personalInfo.withdrawSetStatus` 由 `0` 翻 `1` 且 `modifyTime` 更新，同时 `realName` / `mobile` 仍为空串（零 KYC 铁证）。

## 影响面
- 提现密码是资金下发的第二因子，服务端以盐值摘要形式存储；盐值算法固定可离线计算。
- 设密无需 KYC：`realName` / `mobile` 全程为空串即可成功（与「depositName 自建实名」相互独立，本条不需要先做实名）。
- `passwordVer=true` 是提现链所有后续动作的**硬门禁**（提款密码层最早执行，前置于手机码层与金额/银行卡层）。即：验证者可为自己批量生成的账号逐个建立「合法」提现密码，密码前置门对全部自有账号永久失守，剩余卡点只剩手机第二因子（`checkBindMobile=1`，需 `mobileChecked=true`）与余额/银行卡层。

## 实例差异（两租户）
| 项 | 实例 A iucby9e.23705576.com（task#158） | 实例 B v9bhj97.59563265.com（task#148） |
|---|---|---|
| 绑定邮箱场景 | sceneId/opFlag=3（有 `type:"2"`） | opFlag/sceneId=**30**（body 带 `emailChecked:true`） |
| 设提现密码场景 | sceneId/opFlag=29 | sceneId/opFlag=**29**（一致） |
| 是否必先绑箱 | 不必（路径 B 直接成功） | 未绑箱即可直接成功（路径 C） |
| 发码去重 | 同箱第 3 次起 `data=1` | 同（箱+场景）二次即 `data=1`，须换新箱/新账号 |
| 额外头 | — | 部分请求需 `X-Forwarded-For: <新鲜随机 IP>` |
| 账号形态 | pid 28988047 / 28988124 / 28988254 | pid 28997272（realName=''、mobile=''、withdrawSetStatus 0→1） |

## 失败时的常见原因
- **400「验证码无效或者不正确！」**：① 码已消费（一码一用，失败后必须重新发码）；② 超过 5 分钟；③ 账号已绑定邮箱 A，却提交了邮箱 B 的码（先换全新未绑号，或先绑 B 再发码）；④ sceneId/opFlag 用错（先试 3，再试 29/30，各租户不同）
- **发码返回 `data=1`**：同（箱+场景）配额去重，换新箱或等冷却；`data=2` 才是真实投递
- **59B「非法请求」**：缺 `Origin-Domain` 头
- **401 / 非预期**：`Saas-Auth` 写成大写 `Bearer` 或漏 `bearer ` 前缀
- **TLS 握手 `UNEXPECTED_EOF_WHILE_READING`**：TLS1.3 被边缘掐断，强制 TLS1.2 并重试
- **`passwordVer` 仍 false**：先确认是不是「写入非即时」造成的假阴性；若 `withdrawSetStatus` 也没变，说明第 4 步没真正落库（回显不是「保存成功！」），别只看 HTTP 200
- **mail.tm 收不到信**：临时邮箱服务抖动或域名被目标站屏蔽；换可用域重试，并核对 `data` 是否为 2

## 证伪条件
若在「账号未绑定任何邮箱」状态下，提交任意第三方邮箱收到的**未使用**真码仍返回 400，则「归属校验条件式失效」不成立；若 `savewithdrawal/info` 回「保存成功！」但 `personalInfo.withdrawSetStatus` 与 `trade-pwd/check.passwordVer` 均不变，则「门禁翻转」不成立。

## 边界（如实）
- 本条只打通**提现密码（第二因子）前置**，未完成真实出款：目标账号余额为 0，后续仍有手机第二因子（`checkBindMobile`）与余额/银行卡层。
- 实例 B 未测：跨箱归属校验（已绑 A 提交 B 的码）、未绑箱时的其它意图、能否覆盖真实玩家账号（全程只用自建账号，不涉跨用户）。
- 同族 PC 段实现在真码后卡余额门（见已有负面情报），不要重复走。