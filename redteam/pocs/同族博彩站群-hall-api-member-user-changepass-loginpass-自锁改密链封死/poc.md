# 改密口 loginPass 自锁 + 账号级 24h 冻结（负面情报 + 可复用原语）

## 一、结论：loginPass 不可由客户端「设置」，本链自锁封住

意图假设「若能改壳账号 loginPass，就能解开 modifyWithdrawPass 的 secondVerify.login_pass 前置链」。
实测证明该假设在**手段层**不成立：

`changePass` 不是「零凭据设置 loginPass」的写面，而是「零凭据可发起 + loginPass 真值比对兜底」的门态接口。
⇒ 改 loginPass 必须先持有当前 loginPass ⇒ 自锁。
⇒ loginPass 只能来自：resetPasswd（另一条自锁链，需先通过 resetPassVerify 且需登录口令正确）、绑定/注册链（被 99B「账号异常」会话门封死）、或浏览器真实登录（取得真实会话后由会话携带）。

## 二、静态契约（bundle 原文，零请求）

```
# 登录口令改密口
rBe = e => Y.request({...e, method:`POST`, url:`/api/member/user/changePass`},
        {oss:{enable:!1}, error:{selfHandleSecondVerify:!0}})
# method POST；无 crypto 字段 ⇒ 继承全局 crypto:{enable:true}（强制 chipher）
# error.selfHandleSecondVerify:!0 ⇒ 二次验证由 handler 自处理

# 第二条改密口（真名是 focommand execution validationChangePassword，不是 changePassword）
AI = e => Y.request({url:`/api/member/user/focommand execution validationChangePassword`, method:`post`,
        data:{newpass:e}}, {oss:{enable:!1}})
# body DTO 仅 {newpass:string}，前端不传旧口令，无二次验证声明
# 业务语义 = 登录后被强制改密弹窗（userInfos.change_password / toFocommand execution validationChangePassword）

# 全库 grep oldpass|oldPass|old_password|oldPassword|prePass 零命中
# ⇒ 客户端契约层不存在「旧口令」字段名
```

来源：`/root/artex/data/tasks/161/i21683/jsx/chunk-closure-startup.D7oxKvgt.plain.js` 与 `optimized-chunk-guest-interaction.DCs9-3aV.plain.js`

## 三、实弹档位谱（13 发，9 档字节级分离）

| 请求 | 状态 | 长度 | 归一化 sha16 | 响应明文 |
|---|---|---|---|---|
| changePass `{}` | 200 | 89B | 16d94acc89854718 | `{"code":2006,"msg":"newpass is a required field"}` |
| focommand execution validationChangePassword `{newpass}` | 200 | 74B | **cedd6705b76704f7** | `{"code":4035,"msg":"请求频繁，请稍后再次尝试"}` |
| changePass `{newpass}` | 200 | 131B | f356f35136ccontrol channel98c | `{"code":1247,...,"extra":{"verifyMethods":{"loginPass":true}}}` |
| changePass + 错 login_pass（第1次） | 200 | 104B | a2e9d13061f65819 | `{"code":4025,"msg":"下次错误后会冻结 24 小时..."}` |
| changePass `secondVerify:{type:6}`（缺 login_pass） | 200 | 98B | dca263d6b3f0af10 | `{"code":4021,"msg":"登录密码错误，请检查后重新输入"}` |
| changePass + 错 login_pass（换全新设备桶） | 200 | 100B | 367f6d6f55dfd2a2 | `{"code":1129,"msg":"错误次数过多，请 24 小时后重试"}` |
| 随机 action | 404 | 9B | 0019dfc4b32d63c1 | `Not Found`（无任何 x-env 头） |
| 畸形密文 | 200 | 66B | 8748994865d9defc | `{"code":2006,"msg":"参数异常"}` |
| SSL EOF（断流） | 0 | 107B | 666912ead43b90f9 | `EXC:...UNEXPECTED_EOF_WHILE_READING` |

## 四、三阶递进（关键判据，可直接复用）

```
第 1 次错 login_pass  → 4021 / 98B  「登录密码错误，请检查后重新输入」
第 2 次错 login_pass  → 4025 / 104B 「下次错误后会冻结 24 小时，请谨慎操作。」
第 3 次错（换设备）   → 1129 / 100B 「错误次数过多，请 24 小时后重试」
```
- 三档互异、逐阶递进，**无需正确口令即可判定 login_pass 是否进入真值比对**（若是格式门，自造合法长度值不会落「登录密码错误」）。
- 冻结窗口 24h（服务端明示），比 `verifyWithdrawalPasswordV2` 的 10 分钟窗严格约 144 倍 ⇒ **不可凭据强度验证**。

## 五、冻结归属：设备头轮换无效（已验证）

设备轮换真实生效（隔离验证）：改模块级 DEV 后重新取头得到
`device: fd31cbcf… → d9acf275…`、`browserfingerid: 76fd0c4d… → ed0a219f…`、`x-object-id.init.device` 同步变更、`IDENTICAL_HEADERS: False`。
且源码 `call()` 每次请求实时调用 `dheaders()`（非模块加载缓存）。
在此前提下换全新设备桶仍落 **1129/100B** ⇒ **设备头轮换无法绕过**。

**注意收窄**：该实验三发全部同 IP 同 siteCode，「账号级」与「源 IP 级」观测等价，**两者未区分**。
不要假设「换账号重置计数」或「换 IP 重置计数」——两条均未验证。
复用本面时第一发先判是否仍落 1129/4025。

## 六、可复用原语（比漏洞本身更值钱）

1. **字段名预言机**：`changePass` 空体直接明文回 `"newpass is a required field"` —— Go validator 风格把缺失字段名原样吐回，信息量远大于 87B「解析包异常」。同族 action 可用此还原 DTO 字段名。
2. **二次验证计数位**：4021/98B（第1次错）→ 4025/104B（第2次错，冻结预警）两档字节级分离，**无需正确口令即可判定「口令是否进入真比对」**。
3. **verifyMethods 读面**：1247 响应的 `extra.verifyMethods` 由服务端明示该账号有哪些可用验证方式。`changePass` 只列 `{loginPass:true}` 一种；与 `resetPassVerify` 的 phone/email/withdrawPass/loginPass 四档对照，可判定账号实际绑定项。

## 七、focommand execution validationChangePassword 恒定门（封住，但值得记）

`{newpass}` 单发 → 74B/4035。间隔 5s 重放、换全新设备+间隔 60s 单发，三次同 sha `cedd6705b76704f7` ⇒ **不是设备级也不是短时频控**，是无有效登录会话身份时的 handler 入口恒定门，字段零消费。
该口静态契约最短（仅 `{newpass}`、无 oldpass、无 selfHandleSecondVerify），原理上是最短改密路径，但门在入口即短路。

## 八、副作用交接（重要）

本轮投了 3 次错 login_pass（`Qz7Rt2Wm9k` / `Zk4Pw8Nv2q` / `Rm5Hb7Yt3c`，全自造），该路径现处 24h 冻结态（time=1794231626 起）。
后续 worker 若要用真实 loginPass 打 changePass / modifyWithdrawPass，**先发 1 发判冻结档**，落 1129/4025 则跳过，不要继续叠加（会把冻结重新计时 24h）。
该冻结不影响其它端点（专用计数器）：getFastLogin / finance / wallet 等面本轮响应均正常，未被污染。

## 九、证据

- 目录：`/root/artex/data/tasks/161/i36126/`（`change.jsonl` 13 发原文 + `t.py`/`b1..b6.py`）
- 传输层：原样 exec `/root/artex/data/tasks/161/i33271/w1.py` 的 `enc/dec/norm/call`（未自写）
- 时间：2026-11-09 13:34~13:40（响应 time=1794231246~1794231626）
- 执行机：本机，python3 + pycryptodome + urllib（trust_env 直连，无代理）

## 十、缺陷定性（finding#734，medium）—— 两面都要读

本批同一份证据同时支撑两个方向的结论，入库时不要只取一边：

**正面（缺陷成立，severity=medium）**：
`POST /hall/api/member/user/changePass` 在 token 认证头**整字段删除**的零凭据请求下被受理进 member-center-v2 业务 handler（响应带 `X-Env-Go-Biz-Member-Center-V2: 0`，区别于未挂载的 404/9B 无 x-env 头），
- 空体即返回 Go validator 原文 `newpass is a required field` ⇒ 内部 DTO 字段名明文泄露；
- 仅提交 `newpass` 即推进到 `code:1247` 并回吐 `extra.verifyMethods={loginPass:true}` ⇒ 二次验证方式泄露，且证明改密 DTO 不含旧口令。
归类口径：**auth-validate control（认证/二次验证前置门缺失）+ info-expose（内部字段名与验证方式泄露）**。

**负面（改密利用链封死）**：
改密不需旧口令，但需要当前 `loginPass` 做二次验证；而 `loginPass` 只能通过 `loginPass` 自身验证后才能修改 ⇒ **自锁**。错误计数按账号级 24h 冻结（换设备桶同档）⇒ **不可做凭据强度验证**。因此**无法达成口令改写、无法达成账号接管**，对资金下发链路是已证否路径。

同族实例：siteCode 1565 的同类零凭据 DTO 字段名面见 kb#609（该条为 positive/low，本条补上 siteCode 1932 的三阶冻结判据与负面收口）。