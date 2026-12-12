# WG-lobby siteCode=30086 · createAccountV2 建号 + 归属强制

## 0. 端点与信封
- `POST https://<api_domain>/hall/api/agent/promote/createAccountV2`
- 头：`siteCode: 30086` / `currency: USDT` / `token: <session_key>` / `x-object-id: {"uid":"<uid>"}` / `x-data-mode: chipher` / `Content-Type: text/plain`
- 会话档 key = `md5(session_key + uid)[:16]`，IV = `5421698523412578`，AES-128-CBC + zeroPad + base64 裸密文（无 JSON 外壳）
- 匿名对照档：token = 站点 staticToken（`GET /hall/api/gohal/getSysInfo?os_type=4` 的 data.token），key = `md5(t + md5hex(t))[2:18]`
- 直连：`urllib` 用 `ProxyHandler({})`、`requests` 用 `trust_env=False`、curl 加 `--noproxy '*'`；本族 HTTP 恒 200，判据只能看解出来的 body

## 1. 建号可用性矩阵（siteCode=30086）
| 叶 | 身份 | body | 回态 |
|---|---|---|---|
| getCreateAccountConfig (GET) | 匿名 static | - | {"batchCreateDirect":"2","batchCreateMember":"2","batchCreateAgent":"2"} |
| batchCreateAccount | 匿名 k1 | {accountType:2,list:[...]} | 41060 没有此类型账号开户权限 |
| batchCreateAccount | 会员 kuid | accountType:2 / 9 | 41060 批量创建直属功能已关闭 |
| batchCreateAccount | AgentPC fromClub=3 | accountType:9 | 41060 批量创建直属功能已关闭 |
| createAccountV2 | 会员 kuid | {username,password,userType:1} | 200 code=1「返回成功」+4 个 x-env 头 |
| createAccountV2 同名重放 | 会员 kuid | 同上 | 200 {"errorCode":41061038,"code":1038,"msg":"会员账号已存在，不能开户"} |
| createAccountV2 | 匿名 k1 | 同上 | 41060 没有此类型账号开户权限 |
| createAccountV2 | 会员 kuid | {…,accountType:9,rateList:[],realName} | 41060 参数异常（未落库） |

## 2. 归属参数矩阵（本轮新增，finding#308）
会员 kuid 信封，uid=826240943，`userType:1`，正文只换归属字段：

| 归属字段 | 值 | 回态 |
|---|---|---|
| parentUserIdx | 826240943（本人） | code=1 |
| parentUserIdx | 999999999（不存在用户） | **code=1** |
| agentName | zz30086a0d16f | code=1 |
| inviterId | 826240943 | code=1 |
| promoterUserIdx | 826240943（已存在用户名重放） | 1038 会员账号已存在，不能开户 |

→ `parentUserIdx/agentName/inviterId` 全部**不影响受理**，连不存在的上级 uid 也照样 code=1：归属参数被忽略/不校验。

## 3. 归属实际由会话强制决定（决定性判据）
建号后回读直属下线列表：
```
POST /hall/api/agent/promote/reportPc/directReportPcV1
body = AES({"pageNum":1,"pageSize":100})
→ 200 {"code":1,"data":{"totalRecords":10,"list":[
     {"userIdx":329222911,"account":"qa4r98lrmk5g","direct":1,...},
     {"userIdx":671362772,"account":"qa6sr5z3ffto","direct":1,...}, ...]}}
```
本次 5 个新号（含 `parentUserIdx=999999999` 建出的 qa6sr5z3ffto）**全部 direct=1 挂在调用会话本人名下**。
即：任意会员可无限自建号，号 100% 计入自己下线 → 自邀请/返佣套利原料。
前提是该租户「全民代理」：`GET /hall/api/agent/promote/reportPc/agentInfo` → `{"isAgent":true,"agentId":10003,"agentDesc":"全民代理","promoteLevelName":"LV1","parentUserIdx":0}`，无需真代理角色。

## 4. 资金影响（阴性，别误报成资金级）
```
POST /hall/api/agent/promote/report/teamDataV2  body=AES({})
→ 200 {"code":1,"data":{"totalMember":5,"directMember":5,"timeCommission":0,
       "totalCommission":0,"canTakeCommission":0}}
```
`finance/user/accountTotal` 16 项全 0。本租户未观察到注册奖励或佣金入账（佣金需下线真实充值/投注），故本条按 unauthorized/medium 记，不写数据篡改或资金损失。

## 5. 复现步骤（照抄）
1. 取一个有效会员 session_key + uid（本例自有测试号 826240943），确认 `agentInfo.isAgent=true`。
2. 按 §0 组头，`kuid = md5(session_key+uid)[:16]`，body = `{"username":"<随机唯一>","password":"<强口令>","userType":1,"parentUserIdx":999999999}` → 期望 code=1。
3. 隔 ≥2.9s 同名重放 → 必须翻 1038「会员账号已存在」才算真落库（本族 HTTP 恒 200，只看首次 200 会假阳）。
4. `directReportPcV1` 回读，新号应出现且 `direct=1`、挂在自己名下 → 归属由 session 强制。
5. `teamDataV2` 核对佣金字段是否仍为 0，决定是否可升格为资金级。

## 6. 常见失败原因
- 走系统代理：返回代理页造成的假 200，必须先做阳性/阴性对照（无代理直连）。
- 漏 `x-data-mode: chipher` 或 `Content-Type: text/plain`：落到头级 403 / 参数异常。
- 用错信封档：匿名 staticToken 配 kuid 派生 → 41060「没有此类型账号开户权限」（这是角色门缺失的表现，不是接口关闭）。
- `accountType:9/16` 等代理类需 phone/email/验证码完整表单，缺字段回 41060「参数异常」且不入库。
- `userType`(1) 与 `accountType` 是两套枚举（2 Normal / 5 Agent / 9 Promote / 15 NormalMember / 16 ProfessionalAgent），别混填。

## 7. 结论
promote 命名空间只校验登录态、不校验角色，且建号的归属完全由会话主体决定、客户端归属参数被判死。攻击面 = 任意会员无限铸号 + 自动成为自己直属下线（自邀请/返佣套利原料）；资金落地取决于该租户是否开注册奖励或佣金，本租户实测为 0。