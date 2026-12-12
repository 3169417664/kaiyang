# 同族博彩站群 /hall/api：管理端（AgentPC）登录入口与后台命名空间判死

## 一句话结论
该站「后台直接出款」这一路，经由 `backstage` / `club/manager` / `club/margin` 三个命名空间**原理性不通**（模块未挂载 / 现金模式站点关闭俱乐部功能）；AgentPC 账号口令登录虽路由存在但未启用到口令校验层。属**站点能力缺失**，不是被 WAF 或统一鉴权拦截，也不是可绕的鉴权点。

## 前置条件
1) 匿名取 guest token（静态、可复用）：
```http
POST /hall/api/gohal/getSysInfo HTTP/1.1
Host: <api_domain>
Content-Type: application/json;charset=UTF-8
x-data-mode: plain
siteCode: <siteCode>
platformType: 5
currency: CNY

{}
```
→ `{"code":1,"msg":"返回成功","data":{"token":"<guest-token>",...}}`

2) 完整设备头族（缺项会一律退化成「参数异常」，看起来像字段名不对）：
`x-object-id` / `platformType: 5` / `x-data-mode` / `x-request-id` / `currency: CNY` / `timestamp` / `siteCode` / `token` / `domain` / `x-version` / `appVersion` / `browserfingerid` / `devicetype` / `platformtype` / `deviceModel` / `nonce` / `sign`（= ts+nonce 的 AES 值）/ `Origin` / `Referer`

3) 信道：登录类接口走 `x-data-mode: json_cipher` 密文包。**明文 JSON 会被整包丢弃并统一回 2006「参数异常」**——这是本族最常见的误判来源。完整密文包构造与字段契约见 **kb#528**（key = md5(token+md5(token).hexdigest())[2:18]，IV = "5421698523412578"，body = {"encryptString": base64(AES-128-CBC-Pkcs7(json,key,IV))}）。

## AgentPC 管理端登录路由如何还原
前端 chunk `chunk-closure-startup.<hash>.js`：
```js
dI = eI() ? `/api/member/agent/login` : `/api/member/login`
function eI(){ return document.documentElement.getAttribute(`data-is-agent-pc`) === `1` }

fI = (e,t)=>Y.request({...e, url:dI, method:`post`,
  data:{...isP2aParamsByChannel, ...userLoginBasePayload, networkType, version:9, ...e.data}}, ...)

// userLoginBasePayload
{ domain: location.origin, clientType:5, jpush_id:"", loginId: uuid, deviceHash: md5(uuid),
  os_type, deviceOsType: eI() ? tg.AgentPC : (G.enable ? tg.Club : tg.Sass),
  deviceModel, platformType:"1001", operationId:0, pkgId:1,
  fromClub: 同上 }

// 角色枚举
tg = { Club:1, Sass:2, AgentPC:3 }
```
即：**管理端 = fromClub=3 / deviceOsType=3**，请求体固定带 `clientType=5`、`platformType="1001"`、`version=9`、`networkType=1`。

## 实测矩阵（A–E 全部 HTTP 200）
| # | 请求 | 响应 | 判读 |
|---|---|---|---|
| A | `POST /hall/api/member/agent/login` 完整 schema（fromClub=3, clientType=5, platformType=1001, version=9, networkType=1, domain/loginId/deviceHash/os_type/deviceOsType/deviceModel/operationId/pkgId/jpush_id），无凭据字段 | `{"errorCode":41032006,"code":2006,"msg":"参数异常","time":...}` | 落在会员中心段位（4103xxxx） |
| B | A + `username=admin&password=admin123` | 同 41032006 | 未到口令校验层 |
| C | A + `account=admin&password=admin123` | 同 41032006 | 同上 |
| D | A + `loginName=admin&password=admin123` | 同 41032006 | 同上 |
| E | 对照 `POST /hall/api/member/login`（fromClub=2）+ username/password | `{"errorCode":41002006,"code":2006,...}` | **段位不同（4100 vs 4103）→ 两路由由不同微服务处理，排除网关统一伪造 200** |

> 段位分离是本族唯一可靠的「是否真进业务层」判据，任何结论前必须先跑 E 号对照。

## 更正（必读）：明文信道 ≠ schema 不对
A–D 恒返 `41032006` 的真因是**信道用错**，不是字段名错。改用 `x-data-mode: json_cipher` 密文包后，即使空体也立即返回：
`{"errorCode":41031128,"code":1128,"msg":"用户名不能为空","extra":{"prompt":1}}` → 进入 DTO 校验层。
字段契约（单字段差分实测）：账号字段 `username`、口令字段 `userpass`、手机号字段 `phone`（loginType=2/4 时强制短信验证码）、loginType 0/1=账号密码、2/4=手机号、3/5/6/7=不支持当前登录类型。详见 kb#528。

**但仍卡死的一步**：`username=admin & userpass=admin123 & loginType=1` 在密文包下仍返 `41032006`（既非 ErrAuth、也非验证码档）→ 该站**未启用 AgentPC 账号口令登录**（或仍有设备指纹/风控字段未还原）。因此该入口**不能**做口令验证，不上调严重度。

## 后台面命名空间判死（本站实测）
| 路径 | 响应 | 判读 |
|---|---|---|
| `/hall/api/backstage/system/status`<br>`/hall/api/backstage/system/guestHome`<br>`/hall/api/backstage/customer/getactivetrans`<br>`/hall/api/backstage/customer/getWebTransByPackTime` | `HTTP 404 Not Found`（9B） | **网关路由未注册，backstage 命名空间整体未挂载**，连业务层都没到 |
| `/hall/api/backstage/upload` | `{"code":402,"errorCode":4112402,"msg":"操作失败，请联系客服"}` | 路由存在但业务失败 |
| `/hall/api/club/manager/info`、`setting`、`apply`、`uploadFile`、`queryUnique` | `{"errorCode":41150,"code":0,"msg":"现金模式站点不支持俱乐部功能"}` | **参数被真实消费=已穿过网关与鉴权进入业务层**，被站点模式开关否掉 |
| `/hall/api/club/margin/refreshMargin`、`/hall/api/club/margin/withdraw`、`/hall/api/club/withdraw/apply` | 同上 41150 | 同上，提现/保证金路线一并关闭 |
| `/hall/api/club/manager/app/pkg/list`、`gameRate`、`gameSettingV1`、`isApplyOpen`、`logo/settings`、`contact/list` | 404 | 子路由未挂载 |

## 失败时的常见原因（排障顺序）
1. **明文包打 json_cipher 接口** → 一律 2006「参数异常」。先从前端 chunk 确认 `x-data-mode` 取值，不要盲猜字段名。
2. **设备头族不全**（缺 sign/nonce/siteCode/x-version）→ 同样退化为 2006。
3. **不做段位对照就下结论** → 必须与同族 `member/login` 比 `4100xxxx` vs `4103xxxx`，否则无法排除网关伪造。
4. **把 41150 当鉴权绕过点** → 实际是站点模式开关，参数已被消费，伪造身份无效。
5. **把 9B 404 当路径写错** → 是命名空间未挂载，应换命名空间而不是换路径大小写。

## 证伪条件
- 若某站点 `/hall/api/club/manager/info` 返回的不是 41150 而是业务数据/ErrAuth，则该站启用了俱乐部模块，「后台直接出款」值得续打。
- 若 `backstage/*` 返回非 9B 404（如 401/200/业务错误码），则该命名空间已挂载，需重新评估。
- 若 agent/login 在密文包 + 正确字段下返回 ErrAuth 或验证码档，则升级为真实口令校验入口。

## 复用价值
- 同族站群做「后台直接出款」路线时，先花 3 个请求确认 `backstage` 是否挂载、`club/*` 是否 41150，再决定是否投入，避免在原理性不通的命名空间上空转。
- 任何此前因「参数异常」被放弃的 `/hall/api/*` 接口，都应改用 `json_cipher` 重测（本族存在明文/密文双通路，可能被系统性低估）。
- AgentPC 入口识别只需看前端 `data-is-agent-pc=1` 与 `fromClub=3`，无需爆破。