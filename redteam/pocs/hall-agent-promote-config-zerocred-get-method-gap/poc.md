# /hall/api/agent/promote/config/* 零凭据 GET 全读 + POST 同 action 恒 404 的方法错位假阴性

> 来源：task#154 / finding_id=722（verdict=verified / status=confirmed），2026-11-09
>
> 相关条目：
> - kb#571（siteCode 1932 全 handler 零凭据 fail-open）—— 已记录同类 `GET config/sensitiveData` / `GET config/index` / `POST reportPc/agentInfo` 零凭据可读；本条是 siteCode 1565 的实例 + **方法错位方法论**
> - kb#532 / kb#534 / kb#557（agent/promote/createAccountV2 零凭据）—— 同一 agent-server 的写面
> - kb#531（管理端判死集）—— 其中「9B 404 = 命名空间未挂载」的判读**必须用本条方法二分修正**：9B 404 只能证明「该路径 + 该 HTTP 方法」未挂载，不能证明服务端没有该 action

## 一句话
`/hall/api/agent/promote/config/{sensitiveData,publicConfig,index}`、`getCreateAccountConfig`、`reportPc/agentInfo` 在 **token 头完全删除** 的零凭据下用 **GET** 即被 Agent-Server 受理并返回 `code:1` 真实业务文档；同一 action 换成 **POST** 仍为 404/9B。历史「404 = 未挂载」的结论是只发 POST 造成的方法错位假阴性，且该误判会把三条已挂载路由永久判死。

## 前置条件
- 无需账号 / 会话 / token：**token 头字段整体删除**（不是填假值——填随机假值会被网关设备校验拦成 410099，且响应无 `x-env-*` 头）
- 请求头带 `x-data-mode: chipher` 与设备头族：`siteCode: <site>`、`domain: <主站域>`、`platformType: 5`、`currency: CNY`、`language: zh-CN`
- 只打 API 域名（响应带 `X-Env-Go-Biz-*-Server: 0`）；打主站前端域名会得 SPA 404/310B 假阴性

## 步骤 0：取响应解密种子（非身份凭据）
```http
POST /hall/api/gohal/getSysInfo HTTP/1.1
Host: <api_domain>
Content-Type: application/json

{}
```
→ 200，`data.token = <REDACTED>`（该站匿名下发、可复用；**只用于本地派生 k1，不是登录凭据**）

派生与解密：
```
k1  = md5(token + md5(token))[2:18]        # 16 字节 hex 字符串
AES-128-CBC + ZeroPadding
IV  = "5421698523412578"
响应密文 → base64 decode → AES 解密 → UTF-8 JSON
```

## 步骤 1-5：零凭据 GET 五条（全部 token 头删除）

### P1 publicConfig（492B）— 最小可判定
```http
GET /hall/api/agent/promote/config/publicConfig
x-data-mode: chipher
siteCode: <site>
domain: <主站域>
platformType: 5
currency: CNY
language: zh-CN
```
→ 200，`X-Env-Go-Biz-Agent-Server: 0`，492B；解密：
```json
{"code":1,"msg":"返回成功","data":{
  "promoteShareAdvertiseSwitch":"2","promoteIndexBarrageSwitch":"1","auditRate":0,
  "directNewAccount":1,"agentDisplayParent":1,"agentDisplayAgentSetting":1,
  "agentDisplayTutorial":1,"agentDisplayEntrance":1,"agentDisplayCreateAccount":1,
  "agentDisplayAgentTransfer":2,"promoteDefaultPageConfig":"index"}}
```

### P2 sensitiveData（11756B）— 100 字段可见性配置树
→ 200 / 11756B；解密 `data.dataList` 共 **7 组 100 个叶子项**：
`myDataPage(34)` / `myPerformancePage(3)` / `myCommissionPage(3)` / `directDataPage(30)` / `directBetPage(6)` / `directFinancialPage(18)` / `directTake(6)`

同层开关：`showType=1`、`showName=1`、`openPromoteRealName=2`、`pcAgentExportSwitch=1`、`agentLevelDisplaySwitch=1`、`commissionEmulatorSwitch=1`、`inviteFriendNoDisplayAccountTypes=[]`

价值：字段级「哪些数据 / 业绩 / 佣金 / 下级财务项对代理展示」的完整契约。

### P3 config/index（2112B）— 佣金分级 + OSS 直链
→ 200 / 2112B，`code:1`
`data.agent_levels` = **20 级**（LV1 commission `0` → LV20 `500000000`）
`save_img_url` / `share_img_url` 指向 `<bucket>-<site>-ppp.oss-accelerate.aliyuncs.com/cocos/agent/*.jpg`（第三方 OSS，仅作泄露证据，勿打）

### P4 reportPc/agentInfo（536B）— guest 档案
→ 200 / 536B
```json
{"code":1,"data":{"userIdx":298893814,"userName":"guest_10604861","agentId":10003,
 "agentDesc":"全民代理","isAgent":false,"calcPerformance":0,"todayCommissionRate":0,"auditMul":0}}
```
判读：回显的是**自动绑定的 guest 档案**（`isAgent:false`），不是他人代理数据 → 边界是配置泄露，不是越权读取。

### P5 getCreateAccountConfig（320B）
→ 200 / 320B
```json
{"batchCreateDirect":"2","batchCreateMember":"2","batchCreateAgent":"2",
 "show_phone":0,"show_email":0,"show_real_name":0,
 "register_action_check":0,"registerValidateMode":8}
```

## 步骤 6：方法二分（决定性，必须做）

| 请求 | 结果 | 判读 |
|---|---|---|
| `GET config/sensitiveData`（无 token 头） | 200 / 11756B，`X-Env-Go-Biz-Agent-Server: 0`，可解密 `code:1` | 已挂载且零凭据可达 |
| `POST config/sensitiveData`（同一密文空体，其余头相同） | 200 / **9B "Not Found"** | 该 action **未挂 POST**；历史 404 逐字复现 |
| `GET config/qaI35328rnd`（同前缀随机 action） | 200 / 9B "Not Found" | 排除「GET 被整段放行」与统一伪造 200 |
| `GET agent/promote/agentBasic` | 404 / 9B | 逐 action 差异化挂载，非通配 |
| `GET finance/pay/payTypeV4?type=1` 等 5 条 | 404 / 9B（同路径 POST 为 69B 业务档） | 同一网关内存在 **POST-only** 的 action，反向印证必须双向二分 |

## 判据 / 证伪条件
- **命中**：零凭据（token 头删除）+ 200 + `X-Env-Go-Biz-Agent-Server: 0` + 密文可解密且 `code:1` + 返回真实业务字段（不是 `{"code":0,"msg":"..."}` 占位）。
- **证伪**：
  1) GET 回 404 而 POST 回 200 → 方法归因失效（该 action 是 POST-only）；
  2) 同前缀随机 GET 也 200 且可解密 → 逐 action 差异化挂载结论失效；
  3) 200 档为网关统一伪造回显 → 业务文档结论失效（本条已用 x-env 头 + 可解密 code:1 + 三条 404 对照三重排除）；
  4) `reportPc/agentInfo` 返回非 guest 的他人 userIdx → 升级为越权读取。

## 失败时的常见原因（按概率）
1) **只发 POST 就判「未挂载」** → 本族每个 action 的允许方法由路由注册决定，GET/POST 可能只挂一个。历史探查只实现了 `post_raw` / `post_cipher` 两个发包函数（`i22298/ch.py`），于是把 `config/sensitiveData`、`getCreateAccountConfig` 永久记成 404。**任何 9B "Not Found" 都必须换方法复测一次。**
2) `token` 头填了随机假值 → 410099「当前设备已被登出」且无 x-env 头；要证零凭据必须**整字段删除**。
3) 头族缺 `siteCode` / `domain` / `platformType` / `currency` → 退化成 2006「参数异常」或 410099，看起来像字段名不对。
4) `x-data-mode` 用了 `plain` 打密文接口 → 回退成参数异常。
5) k1 派生错（用了 `md5(token)` 或完整 hexdigest）或 Padding 用了 PKCS7 → 解不开，报「解析包异常」。
6) 打主站前端域名 → SPA 404/310B，误判不存在。

## 定级与影响边界（medium）
成立：
- **认证/鉴权前置门缺失**：完全无会话（token 头删除）即被 Agent-Server 受理并返回 `code:1` 业务文档；
- **代理体系内部配置契约泄露**：字段级可见性开关、审计比例 `auditRate`、开户校验模式 `registerValidateMode`、批量开户开关、20 级佣金门槛全量。

不构成 high：未读取任何他人代理 / 下级数据（`reportPc/agentInfo` 回显自动绑定的 guest），无 token/session 签发，未触发资金动作。

## 修复建议
- 在 agent-server 入口对 `/api/agent/**` 统一挂认证中间件（不要用 `X-Env-Go-Biz-*: 0` 判断是否已鉴权——该头是在 handler 内写的）；
- 路由注册时把 GET 与 POST 一并纳入鉴权白名单审查，避免「POST 有门、GET 忘挂」。

## 证据锚点
2026-11-09 UTC，ARTEX 执行节点 python3 + requests（`sess.trust_env=False` 直连）+ pycryptodome；
脚本与逐发原文：`/root/artex/data/tasks/154/methoddiff/{p6_get2.py,p8_ctl.py,p9_dec.py,p6_get2.json,p8_ctl.json}`

静态依据（零发包，三份独立 chunk 一致）：前端 chunk 中
`z.request({url:'/api/agent/promote/config/sensitiveData', method:'GET'},{token:{type:'staticOnly'},...})`；
同形态：`publicConfig`、`getCreateAccountConfig` 亦为 `method:'GET'` + `token:{type:'staticOnly'}`。