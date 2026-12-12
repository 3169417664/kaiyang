## 端点与信封
- POST https://<api_domain>/hall/api/agent/promote/createAccountV2
- 头：siteCode / currency / token:<session_key> / x-object-id:{"uid":"<uid>"} / x-data-mode:chipher / Content-Type:text/plain
- key=md5(session_key+uid)[:16]，IV="5421698523412578"，AES-128-CBC，base64 裸密文
- 匿名对照：token=站点 staticToken（GET /hall/api/gohal/getSysInfo?os_type=4 取），key=md5(t+md5hex(t))[2:18]

## 实测矩阵（siteCode=30086）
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

## 结论
promote 命名空间只校验登录态、不校验角色（任何普通会员可建号，且不走 geetest4/短信/邮箱验证码）；本租户批量建直属站点级关闭，故铸 agent 类型号未成功。accountType 枚举：2 Normal / 5 Agent / 9 Promote / 15 NormalMember / 16 ProfessionalAgent。
