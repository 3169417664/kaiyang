# /hall/api/finance/certify 审核与提现查表层零凭据受理（siteCode 3723）

## 一、一句话结论

在 **token 头整字段删除**（A 态，不是填空值/假值）的前提下，`finance/certify` 命名空间下的审核/提现**查表层**全部 `code:1` 业务成功：

| 端点 | 结果 | 性质 |
|---|---|---|
| `POST /hall/api/finance/certify/auditRecord` `{"page":"1","pagesize":"10"}` | `200 / 88B` `{"code":1,"msg":"返回成功","data":[]}` | 审核记录查表被零凭据受理（guest 上下文无流水，data 恒 `[]`） |
| 同端点 `{}` | `200 / 80B` `{"errorCode":41050,"code":0,"msg":"page is a required field"}` | DTO 必填直出 ⇒ 校验发生在身份/权限判定**之前** |
| 同端点 `{"page":1,...}`（page 为数字） | `200 / 97B` `解析包异常(error : <16hex>)` | page 必须是 **string** 类型 |
| `POST .../getWithdrawFee` `{"amount":100,"withdrawTypeId":1,"currency":"CNY"}` | `200 / 300B` `code:1`，`data{amount:"100",fee:"0",feeType:1,channelAmount:"100",realAmount:"100",currency:"CNY"}` | **真实消费入参并回写计算结果**，非模板回显 |
| `POST .../getWithdrawFeeSetting` `{}` | `200 / 172B` `code:1` `{exemptWithdrawFeeTime:0,todayExemptWithdrawFeeTime:0}` | 提现手续费豁免配置零凭据可读 |
| `POST .../withdrawTaskInfo` `{"id":1}` | `200 / 72B` `{"errorCode":41050,"code":0,"msg":"record not found"}` | 服务端**真实按数字 id 查库**后返回不存在 |
| 同端点 `{"id":"1"}` | `200 / 97B` `解析包异常` | 类型 oracle：id 是 **number** DTO 字段 |
| `POST /hall/api/agent/promote/transfer/amount` `{}` | `200/108B` `code:1` `{amount:2000}` | 零凭据读代理划转额度 |
| `POST /hall/api/agent/promote/report/reward/myCommissionDetail` / `myPerformanceDetail` / `index/settleTime` | 均 `200/192B` `code:1` | 佣金/业绩/结算时间零凭据可读 |
| `POST /hall/api/active/withdraw/getAllActive` `{}` | `200/128B` `code:1` `{activeList:[],SmallTypeMap:null}` | 活动提现配置 |

同时证否（写面）：

- `finance/certify` 下 **24 个调账/出款词**（adjustBalance / changeBalance / adjust / adjustAmount / modifyBalance / manualAdjust / updateBalance / adjustCredit / changeAmount / addBalance / deductBalance / recharge / credit / payout / remit / cashOut / manualWithdraw / transfer / remitAccount / transferAccount / auditStatus / batchAuditStatus / auditRecordList / withdrawAuditList）GET+POST 共 48 发 → **全部 `404 / 9B "Not Found"`**（sha16=`0019dfc4b32d63c1`，与随机名阴性对照逐字节同形）⇒ **未注册**，不是被墙。
- 审核动作族另 **26 词**（audit / auditPass / auditReject / pass / reject / updateStatus / batchAudit / examine / review / auditTask / auditWithdraw / withdrawAudit / withdrawTaskDetail / withdrawTaskPageList / updateAuditStatus / auditBatch / batchPass / batchReject / getAuditTask / auditLog / withdrawOrderList / withdrawOrder / auditTaskCount / withdrawAuditTaskList / auditTaskPageListV3）GET+POST 共 52 发 → **全部 `404 / 9B`**。
- `withdrawRecord` / `withdrawInfoV2` / `withdrawInfoV3` / `withdrawAccountInfo` 全参 → `200 / 95B` `41050 您的账号无权限，请联系客服`（**已注册但挂身份门**，与 `{}` 逐字同形）。
- `pinAuditTask` **已注册**（非 404/9B），但对 `{}` / `{"id":"1"}` / `{"id":1}` / `{"page":"1","pagesize":"10"}` / `{"auditTaskId":"1","status":"1"}` / `{"pin":"1"}` 六形态均回 `200/97B「解析包异常(error : <rand>)」` ⇒ **信道/DTO 包装格式未覆盖**，属未判态，不是身份门。

## 二、前置条件

1. 零账号零凭据；**token 头必须整字段删除**（填随机假值会被网关 410099「当前设备已被登出」拦在业务层之外）。
2. 目标必须是「同后端网关」域名，**不是主站前端域名**：主站 `/hall/api/*` → SPA 404/310B（假阴性）。
3. 请求体走 chipher 信道：`AES-128-CBC / ZeroPadding`，key = `md5(staticToken + md5(staticToken))[2:18]`，`IV="5421698523412578"`，body 为 base64 裸密文。
4. `staticToken` 用站点**公开静态游客 token**（匿名下发、可复用，不是身份凭据）：`POST /hall/api/gohal/getSysInfo {}` → `data.token`，或 `POST /hall/api/member/getFastLogin` 零凭据回吐 `session_key`。
5. 请求头带设备头族：`siteCode: 3723`、`currency: CNY`、`language: zh`、`x-data-mode: chipher`、`content-type: text/plain` 等。
6. 全程 `curl --noproxy '*'` 直连；串行间隔 ≥0.9s。

## 三、复现步骤

### 0) 信道与业务层阳性对照（必须先过，否则后面全是假阴性）
```
POST /hall/api/member/getFastLogin
Host: <同后端网关>
x-data-mode: chipher
content-type: text/plain
siteCode: 3723
currency: CNY

<base64(AES-128-CBC('{}'))>
→ 200 / 2392B
  {"code":1,"msg":"返回成功","data":{"session_key":"<uuid>","username":236986649,...}}
```

### 0b) 阴性对照（证明"未注册"与"路由不存在"的区别）
```
POST /hall/api/agent/promote/zzz_<12hex>   → 404 / 9B  "Not Found"（服务 mux 未注册）
POST /hall/api/zzz_<12hex>                 → 404 / 36B {"error_msg":"404 Route Not Found"}（网关路由表 miss）
```
**两档 404 语义不同**，做负结论时必须先钉住这两条基线。

### 1) 审核记录查表层（决定性命中 A）
```python
body = {"page":"1","pagesize":"10"}     # page 必须字符串
# → 200 / 88B {"code":1,"msg":"返回成功","time":<epoch>,"data":[]}
# 复现 5 次以上：字节数恒 88，sha16 一致，仅 time 变
```
参数校验顺序取证：
```python
{"":}                    → 200/80B {"errorCode":41050,"code":0,"msg":"page is a required field"}
{"page":1,"pagesize":10} → 200/97B 解析包异常      # page 必须 string
```
⇒ DTO 校验发生在任何身份/权限判定之前；给出正确类型后直接 `code:1` 业务成功。

### 2) 提现手续费真实计算（决定性命中 B）
```python
{}                                            → 200/300B code:1 data{amount:"0",fee:"0",feeType:0,channelAmount:"0",realAmount:"0",currency:""}
{"amount":100,"withdrawTypeId":1,"currency":"CNY"}
                                              → 200/300B code:1
                                                data{amount:"100",fee:"0",feeValue:"0",feeType:1,
                                                     channelAmount:"100",realAmount:"100",currency:"CNY",
                                                     activeRewardAmount:"0",activeWithdrawAddAmount:"0"}
```
单变量对照：只改 `amount`，`amount/channelAmount/realAmount` 同步变化 ⇒ 服务端真实计算，不是固定模板。

### 3) 审核任务详情真实查库（决定性命中 C）
```python
{"id":1}    → 200/72B {"errorCode":41050,"code":0,"msg":"record not found"}
{"id":"1"}  → 200/97B 解析包异常        # id 为数字 DTO 字段
{"withdrawTaskId":"1"} / {"taskId":"1"} / 追加未知字段 → 均 72B record not found
```
`record not found` 与 `解析包异常` 的 72B/97B 二分，证明已进入 handler 并真实查库，而非统一拒绝。

### 4) 写面判死（负结论，必须做，避免误报）
```
24 个调账/出款词 × (GET+POST)  = 48 发 → 全部 404/9B，sha16=0019dfc4b32d63c1
26 个审核动作词 × (GET+POST)   = 52 发 → 全部 404/9B
```
与随机名阴性对照 `0019dfc4b32d63c1` 逐字节同形 ⇒ **未注册**（不是被墙、不是权限门）。

## 四、判据表

| 观测 | 含义 |
|---|---|
| 88B `code:1 data:[]` 且多次复现字节稳定 | 查表层被零凭据受理（业务层真执行） |
| 80B `page is a required field` | DTO 必填直出，校验先于身份判定 |
| 97B `解析包异常(error : <hex>)` | 类型/包装错配（假阴性），按类型二分重试而不是判死 |
| `getWithdrawFee` 入参变化 → 回显同步变化 | 服务端真实计算（非模板） |
| 72B `record not found` | 已进 handler 并真实查库 |
| 95B `您的账号无权限` | 已注册但挂身份门（与 404/9B 严格区分） |
| 404/9B 与随机名 sha16 相同 | 未注册 |
| 404/36B `404 Route Not Found` | 网关路由表 miss |

## 五、方法论校正（本批最重要的两条）

1. **`:7988` 不能用来判活**：该端口是 **OSS 静态对象层**，`POST` 直接回 `405` + 阿里云 XML 错误，不代表应用网关在/不在。判活必须打 `/hall/api/*` 真网关域（响应带 `x-env-go-biz-*` 头）。
2. **GET / POST 是逐端点独立注册的**：只枚举一种方法会得出错误结论（同 action 另一种方法可能 404，也可能 200）。任何"某端点不存在"的结论必须 GET+POST 都发过。

## 六、失败时的常见原因

1. **401 / 410099「当前设备已被登出」** → token 头没删干净（要**整字段删除**，不能留空串或假值）。
2. **97B 解析包异常** → 类型错配。按 DTO 二分：`page` 必须 string、`id` 必须 number；先发 `{}` 拿必填字段名，再逐个试类型。
3. **打到主站前端域名** → SPA 404/310B，不是网关。
4. **走了代理** → 响应被改写；必须 `--noproxy '*'`。
5. **AES 解密失败/乱码** → key 不是 `md5(staticToken+md5(staticToken))[2:18]`，或用了 Padding 而非 ZeroPadding，或 body 多了 base64 之外的包装。
6. **把 404/9B 当成"存在但被拦"** → 必须与随机名阴性对照做 sha16 比对。

## 七、影响定级（medium，不夸大）

- 已证实：审核记录查表、提现手续费计算、提现设置、审核任务详情、佣金/业绩/结算时间等**读面**在零凭据下 `code:1` 业务成功。
- 未取得：任何跨用户审核流水（guest 上下文 `data` 恒 `[]`）、任何调账/出款/上分能力（同命名空间内无此类端点）。
- 风险方向：`withdrawTaskInfo` 一旦猜到真实 id 即可回吐审核任务详情；`getWithdrawFee` 可被用来测绘费率与到账额（社工/定价情报）。