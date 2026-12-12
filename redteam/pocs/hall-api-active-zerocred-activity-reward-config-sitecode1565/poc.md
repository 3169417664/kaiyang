# /hall/api/active/* 零凭据读取活动奖励配置（active-server-v2）

> 来源：task#154 / finding_id=762（verdict=verified / status=confirmed），2026-11-09
>
> 相关条目：
> - kb#723 `/hall/api/agent/promote/config/*` 零凭据 GET 全读（同站 siteCode 1565）+ 同一套 GET/POST 方法错位方法论
> - kb#643 `/hall/api/active/*` 写族门位于密文解析之前（negative）—— 本条补上**读族是通的**这一半结论
> - kb#772 `GET /hall/api/lobby/finance/getPayFieldOss` 零账号读支付渠道字段契约（同站，同为 finance 读面）
> - kb#571 / kb#534 / kb#532 同族 /hall/api 零凭据 fail-open 族

## 一句话
`/hall/api/active/{getByTemplate, recharge/financeGiveReward, pop_canReceiveReward, rechargeFund/currentPeriodReward/get, unreceiveAwardList}` 在 **token 头完全删除** 的零凭据状态下被 `active-server-v2` 受理并返回 `code:1` 真实业务文档，泄露进行中活动的奖池/金额区间/领取上限、充值奖励领取门槛真值，以及领取风控判定的 14 项键名全集；响应头 `X-Env-Go-Biz-Active-Server-V2: 0` 直证进入 active 微服务。另实证 `getByTemplate` **只挂 GET**，历史按 POST 打进 404 是方法错位假阴性。

## 前置条件
- 无需账号 / 会话 / 票据：**token 头字段整体删除**（不是填空值，也不是填假值 —— 随机假 token 会被网关拦成 410099 且响应无 `x-env-*` 头）
- 只打 api_domain（响应带 `x-env-go-biz-*` 头）；打主站前端域名会得 SPA 404/310B 假阴性
- 头族：`siteCode: <site>`、`domain: <主站域>`、`platformType: 5`、`currency: CNY`、`language: zh-CN`，按接口选 `x-data-mode: chipher`（密文体）或 `plain`（GET 无体）
- python3 + pycryptodome + requests（`sess.trust_env=False` 直连），或 curl `--noproxy '*'`

## 步骤 0：取响应解密种子（非身份凭据）
```http
POST /hall/api/gohal/getSysInfo HTTP/1.1
Host: <api_domain>
content-type: application/json;charset=UTF-8
x-data-mode: plain
siteCode: 1565
platformType: 5
currency: CNY
language: zh-CN
domain: <主站域>

{}
```
→ 200 / 7858B，`data.token = <REDACTED>`（该站匿名下发、静态可复用，**只用于本地派生 k1，不是任何账号凭据**）

```python
k1 = hashlib.md5((token + hashlib.md5(token.encode()).hexdigest()).encode()).hexdigest()[2:18]
IV = b"5421698523412578"
# 请求体：AES-128-CBC + ZeroPadding + base64
# 响应体：base64 decode → AES-128-CBC → 去填充（PKCS7/ZeroPadding 任一报错就换另一个试）
```

## 步骤 1：GET getByTemplate — 进行中活动与红包金额区间（最小可判定）
```http
GET /hall/api/active/getByTemplate HTTP/1.1
Host: <api_domain>
x-data-mode: plain
siteCode: 1565
domain: <主站域>
platformType: 5
currency: CNY
language: zh-CN
（无 token 头）
```
→ HTTP 200，`X-Env-Go-Biz-Active-Server-V2: 0`，4460B 密文；解密：
```json
{"code":1,"msg":"返回成功","data":[
 {"id":383,"name":"17周年庆 红包雨来袭","activeData":{
   "receive_rule":9,"receive_limit":100,"total_amount":10000,
   "red_pack_amount":"0.10,1.00","red_pack_type":2,"rule_type":6,
   "one_day_times":1,"timing_list":[{"duration":10740,"timing":64800}]}},
 {"id":300,"name":"每天三波抢红包","activeData":{
   "receive_limit":10,"total_amount":2000,"red_pack_amount":"0.36,6.88","rule_type":6}}]}
```

## 步骤 2：POST recharge/financeGiveReward — 充值奖励领取门槛真值
```http
POST /hall/api/active/recharge/financeGiveReward HTTP/1.1
Host: <api_domain>
content-type: text/plain
x-data-mode: chipher
siteCode: 1565 / domain: <主站域> / platformType: 5 / currency: CNY / language: zh-CN
（无 token 头；体 = base64(AES-128-CBC/ZeroPadding("{}"))）
```
→ 200 / 14848B，解密 `code:1`：
```json
{"data":{"autoActiveList":[{"activeId":161,"activeName":"当日存 次日领",
  "activeConfigStartTime":1751472000,"activeConfigEndTime":1835452799,"activeConfigSignType":2,
  "userCumRechargeAmount":0,"userCumRechargeTimes":0,
  "canGiveList":[{"id":1,"amount":10,"reward":"0.26,0.60","expectedReward":0.3}]}]}}
```
判读：`amount=10` 是充值门槛，`reward` 是奖励区间，`expectedReward` 是期望值 —— 活动发放规则的完整契约。

## 步骤 3：POST pop_canReceiveReward — 领取风控判定键名全集（14 项）
```http
POST /hall/api/active/pop_canReceiveReward HTTP/1.1
x-data-mode: chipher（无 token 头；密文空体）
```
→ 200 / 748B，解密 `code:1`：`data.surpriseReward.setting.switch="open"`，
`taskCondition` 为**明文 JSON**（键名直接可见）：
```json
{"condition":"25,17","ipLimit":0,"deviceLimit":0,"browserLimit":0,
 "payAmountDay":0,"payTimes":0,"payTimesDay":0,"payAmount":0,
 "realNameLimit":0,"payDays":0,"payDaysDay":0,
 "betAmount":0,"betAmountDay":0,"payBetDays":0,"payBetMultiple":0}
```
另 `receiveDeviceType="2,1,6,5|2,6,3,4,5,7"`。

价值：这是服务端防刷/防套利规则的全部**输入维度清单**（IP/设备/浏览器/当日充值额与次数/累计充值/实名/打码量/打码倍数…），值为 0 说明本活动这些维度未启用，但键名暴露了可被逐项构造绕过方案的判定面。

## 步骤 4：guest 空档案（划定影响边界，必须做）
```http
POST /hall/api/active/rechargeFund/currentPeriodReward/get   → 200/1408B code:1
 {"id":0,"useridx":298893814,"username":"guest_10604861","account_type":1,"currency":"CNY",
  "join_times":1,"status":"ing","bet_status":1,"fund_amount":0,"remaining_bet_code":0}

POST /hall/api/active/unreceiveAwardList                     → 200/216B code:1
 {"totalReward":2000,"totalActivity":0,"count":0,"list":null,"redDotCount":0,"redDotAmount":0}
```
判读：回显的是零凭据自动绑定的 **guest 空档案**（`account_type=1` 试玩、`fund_amount=0`、`list=null`），不是他人数据 → 定级停在配置泄露，不是越权读取他人资金数据。

## 判据 / 假阴性排除（本族必须做）
| 请求 | 结果 | 判读 |
|---|---|---|
| 零凭据 `GET active/getByTemplate` | 200 / 4460B，`X-Env-Go-Biz-Active-Server-V2: 0`，可解密 `code:1` | 读族零凭据可达 |
| 同 action `POST active/getByTemplate` | **404**（历史记录，i22553/p4_all_active.json） | 该 action 未挂 POST，404 ≠ 未挂载 |
| 同前缀随机 action（如 `/hall/api/club/qaRndB38197zz`） | 404 / 9B `"Not Found"`（Go-mux 未挂载档） | 排除「前缀整段放行」与统一伪造 200 |
| `POST /hall/api/gohal/getSysInfo` | 200 / 7858B `code:1` | 通道活性自证（业务档 ≠ 404 档） |

- **命中**：零凭据 + 200 + `x-env-go-biz-active-server-v2` 头 + 密文可解密 + `code:1` + 真实业务字段。
- **证伪**：
  1) 删 token 头复打 `getByTemplate` 回落 41040/403/404 → 零凭据可读结论失效；
  2) `financeGiveReward` / `pop_canReceiveReward` 不再下发 `canGiveList` / `taskCondition` → 配置泄露部分失效；
  3) 200 档实为网关统一伪造回显 → 已用「同前缀随机 action 404/9B」+「getSysInfo 200/7858B 业务档」两档分离排除。

## 失败时的常见原因（按概率）
1) **只发 POST 就判「不存在」**：本族允许方法逐 action 注册，`getByTemplate` 仅 GET；任何 9B `"Not Found"` 都要换方法复测（同 kb#723）。
2) `token` 头填了随机假值 → 410099「当前设备已被登出」且无 x-env 头；要证零凭据必须整字段删除。
3) 打主站前端域名 → SPA 404/310B，误判接口不存在；必须用 api_domain。
4) k1 派生错（用 `md5(token)` 或完整 hexdigest）→ 解密报「解析包异常」。
5) 响应填充方式与请求不同：请求体 ZeroPadding、响应可能按 PKCS7 去填充，两者互试。
6) 头族缺 `siteCode`/`domain`/`platformType`/`currency` → 退化成参数异常，看起来像字段名不对。

## 影响判定与定级（medium，不放大）
成立：
① 认证/鉴权前置门缺失 —— 无会话、无票据、token 头删除即被 active-server-v2 受理并返回 `code:1` 业务文档；
② 商业活动配置全量泄露 —— 奖池总额、单次领取上限、红包金额区间、每日/总次数、开启时段，可直接用于设计刷奖与风控规避；
③ 风控判定键名全集泄露（14 项）—— 暴露服务端防刷规则的全部输入维度。

不构成 high：读到的是活动配置与 guest 空档案（`fund_amount=0`、`list=null`），**未读取他人数据、未做任何领取写入**；活动领取族写 action 全部被 41040「试玩账号不能领取」硬兜底（见 kb#643 的写族门位结论）。

## 修复建议
- 在 active-server-v2 入口对 `/api/active/**` 统一挂认证中间件（不要用 `X-Env-Go-Biz-*: 0` 判断是否已鉴权，该头在 handler 内写）；
- 路由注册时把 GET 与 POST 一并纳入鉴权审查，避免「POST 有门、GET 忘挂」；
- 风控配置只下发布尔/展示态，不下发内部判定键名与阈值结构。

## 证据锚点
2026-11-09 15:25–15:35 UTC，ARTEX 执行节点 python3.13 + pycryptodome + requests（`sess.trust_env=False` 直连）；
脚本与逐发原文：`/root/artex/data/tasks/154/remap3/{p0_baseline.py,p0_baseline.json,p1_batch.py,p1_batch.json,p2_dec.py,p2_dec.json,raw_active_getByTemplate.txt,active_getByTemplate.dec.json,FINAL_TABLE.md}`，可逐字重放。