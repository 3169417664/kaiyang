【结论】同族 /hall/api 里两条「疑似免极验签发」的成员 handler 均为死路，判据链如下，可直接照抄省一轮。

## 一、agent/login —— 门序：os_type → clientType → username → userpass → 1124 极验
POST /hall/api/member/agent/login（agent 族错误码前缀 4103xxxx）
| 阶段 | body | 响应 |
|---|---|---|
| 基线 | {} | 84B 41032006「os_type为必填字段」 |
| +os_type | {os_type:4} | 87B 41032006「clientType为必填字段」 |
| +clientType | {os_type:4,clientType:5} | 104B 41031128「用户名不能为空」extra.prompt:1 |
| +username | +username=<任意> | 101B 41031128「密码不能为空」 |
| +password | +password=<口令> | **仍 101B「密码不能为空」⇒ password 不是口令字段名** |
| +userpass | +userpass=<口令> | **94B 41031124 msg=cff289689d0273ca771b5c1ef63dc8db（极验 captcha_id）** |

要点：
- 口令字段真名 `userpass`（前端 Gh.Account=1 分支 `{account,userpass,loginType}`）；填 password 会一直卡「密码不能为空」，别误判为"字段链未打通"。
- 1124 档出现时 `loginType:1`、`fromClub:3(AgentPC)` 均不翻档 → 该 handler 在口令校验**之前**挂极验，**口令正确性不构成 oracle**（错口令与对口令在 1124 前逐字节同形），不要在此做口令强度验证。
- 与 member/login 的关系：前端别名表 `agent/login:'/api/member/login'` 只影响 URL，服务端是两个 handler —— member 族错误码 4100xxxx（41002006 / 41001124），agent 族 4103xxxx（41032006 / 41031124）。去重时别当新入口。
- 两 handler 的 1124 门 captcha_id 相同，均 = getSysInfo 的 `geetest_captcha_id.login`。

## 二、temporaryAccountLogin —— 41031335 是站点级关闭态，不是字段缺失
前端真实调用点（chunk-closure-startup.D7oxKvgt.js，函数 hI）：
```
data: { ...isP2aParamsByChannel, ...userLoginBasePayload, networkType: sw(), ...e.data }
e.data = { registerLink: window.location.href,
           currency: currentTryCurrency?.currencyCode,
           localUserid, localUsername }
RJ(): r = Ew().uuid
      localUserid   = r.match(/\d+/g).join('').substring(0,9).padEnd(9,'0')
      localUsername = 'guest_' + r.substring(0,6).padEnd(6,'abc')
userLoginBasePayload = { domain, clientType:(isLite||isWebClip)?2:5, jpush_id:'',
   loginId:<uuid>, deviceHash, os_type:4, deviceOsType:4, deviceModel:<browser.format>,
   platformType:'1001', operationId:0, pkgId:1, fromClub:2(Sass)/1(Club)/3(AgentPC), networkType }
```
判据：
1. `{}` → 87B 41032006「clientType为必填字段」（注意：clientType 传 **0** 会被当未填，回落本档；2 与 5 都有效）
2. 只补 basePayload（13 字段）→ 89B 41031335「不符合临时账号要求」
3. **再补 register 层 4 字段（registerLink/currency/localUserid/localUsername）→ 仍 89B 1335 逐字节同形**
4. 把 localUserid/localUsername 换成站点真实已存在的 guest 身份（如 172762050 / guest_40388226）→ **仍 89B 1335 同形**
⇒ 1335 与客户端提交的身份取值无关，是站点级/部署级关闭态。**别再在 DTO 上追加字段**，到此为止。
5. 反向印证：getSysInfo 明文里 `tryCurrency:"CNY"`、`loginQuickEntryFree/Instant=1`、`loginRegister.tempAccountAutoGenPassword=1` 全是开启态，但 handler 恒回 1335 ⇒ 配置项与 handler 实际开关不一致（配置面缺陷，可作 info-expose 线索）。

## 三、复用口径
- 见到 `4103xxxx` 判 agent 族、`4100xxxx` 判 member 族；`4103xxxx` + 「XX为必填字段」= 已进 DTO 层，可用单键差分继续。
- 见到 `41031335` 直接判该站临时账号面关闭，不要再补 DTO。
- 见到 `41031124` / `41001124` 且 msg 是 32 位 hex = 滑动拼图极验前置挑战，属真实服务端校验（header/DTO/UUID/IP 四维已另案穷尽），转浏览器真实过极验方向。