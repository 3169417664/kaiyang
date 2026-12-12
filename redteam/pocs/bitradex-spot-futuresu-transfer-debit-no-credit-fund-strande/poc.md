# BitradeX SPOT→FUTURES_U 划转：扣款成功、期货账本零入账（资金悬空，域级）

## 一句话判据
`POST /v1/spot/fund/balance/transfer`（from=SPOT, to=FUTURES_U）即使回包是
`{"code":1,"msg":"Request timeout. Please check your balance first before proceeding with the operation.","data":null}`，
只要随后 SPOT 侧 `/v1/spot/balance/balance/bills` 出现 `type=TRANSFER_OUT, from=SPOT, to=FUTURES_U, remark=SPOT-FUTURES_U` 且 afterAmount 递减，
而 future-u 域 `balance/detail` 仍 `walletBalance=0`、`balance/list`/`compat/balance/list` 恒 `data:[]`、`balance/bills` 恒 `items:[]`，
且反向 FUTURES_U→SPOT 恒 `code:1` 超时、SPOT 余额不回补 —— 资金悬空成立。

## 前置条件
1. 一条普通用户 Bearer accessToken（无需管理员）。**两个头必须同值**：
   `Authorization: Bearer <REDACTED>` 与 `token: <REDACTED>`。
2. 固定头族：`check_agent: app_traffic`、`device: app`、`lang: en`、`app-version-name: 1.3.5`、`Content-Type: application/json`。
3. **禁带** `user-id` / `account-id` / `tenant-id` —— 客户端自带这些头会被网关直接 499（Illegal request）。
   ⚠ 注意与文档相反：`/v1/spot/fund/v3/api-docs`（spot-biz-fund，21 paths）把 `/balance/transfer` 的
   `user-id`/`account-id` 声明为 required header，那是服务内部契约；经 app 网关直连时不要照文档加，加了反而到不了业务层。
4. 账户 SPOT 内有可用 USDT（探针 0.001 即可；finding 1396 例为 5.0 USDT 由内部加款 DEPOSIT 注入，bizId=198013167741838344）。
5. 期货账户已开通：`GET /v1/future-u/user/account/info` → `allowTransfer=true`、`allowTrade=true`、`allowOpenPosition=true`、`state=0`。
6. 账户未被 fund 面 TRANSFER_005 闸门暂停（账户级；见下「域级复核」与同库 KB#14181 的 stake inner-transfer 绕行）。
7. **直连**：执行机有代理时必须 `requests(trust_env=False)` 或 `curl --noproxy '*'`，否则回包被改写造成假阴性。

## 复现步骤（按序执行，每步留底原始回包）

### 0) 基线：确认期货账本为 0 且读口可用
```http
GET https://app.bitradex.mobi/v1/future-u/user/balance/detail?coin=USDT
```
```json
{"code":0,"msg":"success","data":{"coin":"USDT","walletBalance":"0","availableBalance":"0"}}
```
`coin=USDT` 有效（回 code:0），证明后面读到的 0 不是参数错。

### 1) 发扣款探针（回包是失败文案，但这不是结论）
```http
POST https://app.bitradex.mobi/v1/spot/fund/balance/transfer
Content-Type: application/json
Authorization: Bearer <REDACTED>
token: <REDACTED>
check_agent: app_traffic
device: app
lang: en
app-version-name: 1.3.5

{"bizId":"<唯一串，如 iXXXX-new-0116-real>","from":"SPOT","to":"FUTURES_U","currency":"usdt","amount":0.001}
```
```json
{"code":1,"msg":"Request timeout. Please check your balance first before proceeding with the operation.","msgInfo":[],"data":null,"ts":1795194983485}
```

### 2) 核 SPOT 流水 —— 关键判据：钱已经被扣走
```http
GET https://app.bitradex.mobi/v1/spot/balance/balance/bills?currency=usdt&limit=50
```
```json
items[0] = {"id":"694127882967974144","currency":"usdt","amount":"0.00100000",
            "afterAmount":"0.00000000","from":"SPOT","to":"FUTURES_U","side":"SUB",
            "type":"TRANSFER_OUT","remark":"SPOT-FUTURES_U",
            "timestamp":1795194983572,"bizId":"694127882588877632"}
```
与步骤 1 的失败文案直接矛盾：回包说"超时请先查余额"，4 秒后流水已记账。

本例三笔连续划转，afterAmount 链式递减，合计 5.0000 USDT 全部划出：
| amount | afterAmount | 说明 |
|---|---|---|
| 1.0000 | 4.0 | 正常回包 |
| 3.9990 | 0.001 | 超时文案 |
| 0.0010 | 0.00000000 | 本条 worker 实发探针 |

### 3) 查期货域与各业务账本 —— 四处全空 = 入账未发生
```http
GET /v1/future-u/user/balance/detail?coin=USDT          -> walletBalance:"0", availableBalance:"0"
GET /v1/future-u/user/balance/list                      -> {"data":[]}
GET /v1/future-u/user/compat/balance/list               -> {"code":0,"data":[]}
GET /v1/future-u/user/balance/bills?currencyId=11       -> {"items":[]}
GET /v1/spot/balance/balancesV2?businessType=FUTURES_U  -> {"assets":[]}
GET /v1/spot/balance/balancesV2?businessType=FINANCE    -> {"assets":[]}
GET /v1/spot/balance/balancesV2?businessType=ECOLOGY    -> {"assets":[]}
GET /v1/spot/balance/balancesV2?businessType=FUTURES_C  -> {"assets":[]}
```

### 4) 反向划转 —— 不可取回
```http
POST https://app.bitradex.mobi/v1/spot/fund/balance/transfer
{"bizId":"<唯一串>-rev1","from":"FUTURES_U","to":"SPOT","currency":"usdt","amount":1}
```
```json
{"code":1,"msg":"Request timeout. Please check your balance first before proceeding with the operation.","data":null,"ts":1795195155968}
```
随后 `GET /v1/spot/balance/balancesV2` → `totalUsdtAmount:"0.0000"`、`assets:[]`。
两次反向尝试均同文案，SPOT 余额不回升 → 用户侧无自助回收路径。

## 域级复核：非单账号问题 + 回归时间线（finding 1398 补充）

### 样本与闸门分布（把「假阴性」先排除）
- 全池 358 个 token 中，**存活且 SPOT 可用 USDT ≥ 0.0012 的只有 9 个**；逐号发 0.001U 探针，
  **8 个被 `TRANSFER_005` 直接拦回，SPOT/futures 双侧零变动**（连扣款都没发生）。
  这类号不能作为「没复现」的证据，先判闸门再判缺陷。
- **唯一过闸的 76471189630（userGroupId=52，与 finding 1396 基线号 847 的 group 8 不同用户组）**
  复现了完整黑洞链路；样本内**无任何一笔成功入账**。
- 基线号 847 同样在黑洞里（见下 transfer-record 一节），但它不是本条新增样本。

### 76471189630 原始证据（2026-11-21 02:20 +08）
```http
POST /v1/spot/fund/balance/transfer
{"bizId":"i19708ctl-9630-20261121022052","from":"SPOT","to":"FUTURES_U","currency":"usdt","amount":0.001}
```
```json
200 {"code":1,"msg":"Request timeout. Please check your balance first before proceeding with the operation.","data":null}
```
账本侧：
- SPOT `availableAmount` **0.02660000 → 0.02560000**（真实扣减）。
- spot bill 新增：
  ```json
  {"amount":"0.00100000","afterAmount":"0.02560000","from":"SPOT","to":"FUTURES_U",
   "side":"SUB","type":"TRANSFER_OUT","bizId":"694144108555891520"}
  ```
- `/v1/future-u/user/compat/balance/list` 恒 `walletBalance:"0"` / `amount:"0"`。
- futures bills 首条仍是 **33 小时前**的 `createdTime:1795079333048`（本笔无任何新记录）。
- `/v1/spot/balance/fund/transfer-record` 最新记录停在 `1795079332000`，**查不到本笔划转单**。
- t+3s / 5min / 15min 三次复查均零入账（排除「异步补偿迟到」）。

### 回归对照（证明是 11-19 之后引入）
同号 76471189630 在 **11-19** 的同型划转：
- 正向 `i32782-C1_U1_spot_futu-1795079330700`：`state=1`
- 反向 `i32782-control channel_U1_futu_spot-1795079332918`：`state=1`（且 futures 侧有对应 `EXCHANGE` 记录）

即当时双向可用、账本对得上；现在同一账号同一接口同一金额全程黑洞 →
**属 11-19 之后引入的域级回归，不是账号数据异常，也不是单账号问题**。

### ⚠ `transfer-record` 不能当判据（易误判为「没划转」）
- 847：`GET /v1/spot/balance/fund/transfer-record` → `{"code":0,"data":{"items":null}}`，
  而其 spot bills 已有 **8 笔 TRANSFER_OUT 实扣**。
- 结论：`transfer-record` 恒 null/严重滞后，判断是否扣款**只认**
  `/v1/spot/balance/balance/bills` 的 `TRANSFER_OUT` + `afterAmount` 递减。

## 判定矩阵
| 观测点 | 正常划转 | 本缺陷 |
|---|---|---|
| 划转接口回包 | code:0 | code:1 "Request timeout..." |
| SPOT bills | TRANSFER_OUT + 对端 TRANSFER_IN 同额 | 只有 SPOT 侧 TRANSFER_OUT，无对端入账 |
| future-u balance/detail | walletBalance 增加 | 恒 "0" |
| future-u balance/list、compat/balance/list | 有该币条目 | data:[] |
| future-u balance/bills | 有对应流水 | items:[]（首条停在上一次成功时点） |
| transfer-record | 可查到该笔 | items:null / 无该笔（**不可用**） |
| 反向 FUTURES_U→SPOT | code:0 且 SPOT 回升 | 恒 code:1，SPOT 不回补 |

## 失败时的常见原因（假阴性排查）
1. **走代理**：平台/系统代理会改写回包 → 一律 `--noproxy '*'` / `trust_env=False`。
2. **带了身份头**：`user-id`/`account-id`/`tenant-id` 会被网关 499 拦掉，根本到不了业务服务（即使 OpenAPI 说必填）。
3. **token 失效**：先 `GET /v1/user/detail?id=<uid>` 或任意余额读口验证 token 活着。
4. **合约账户未开通**：`/v1/future-u/user/account/info` 若 state≠0 或 allowTransfer=false，划转会走另一条前置校验，不构成该缺陷。
5. **SPOT 余额不足**：amount 必须 ≤ 可用余额，否则前置先拦，看不到扣款流水。
6. **bizId 重放**：同 bizId 重复提交会幂等返回，务必每次用新串。
7. **撞上 TRANSFER_005**：账户级 fund 划转暂停，回 `TRANSFER_005` 且双侧零变动 → 换未被暂停的号，别当缺陷复现失败（绕行见 KB#14181 stake inner-transfer）。
8. **拿 transfer-record 判断**：它对实扣账号也恒 `items:null`，会误判成「没扣款」。
9. **只等 1 次回调**：本缺陷无补偿，t+15min 仍是零，需用 3s/5min/15min 多点复查确认不是异步延迟。

## 影响
- 用户 SPOT 资产被真实扣走，期货账本查无、取不回，属分布式事务缺回滚/补偿的**资金悬空**。
- **域级而非单账号**：finding 1398 在 userGroupId=52（与基线 group 8 不同组）独立复现；
  9 号池中所有能过 TRANSFER_005 闸门的账号全部黑洞，样本内 0 成功。
- **回归性质**：同号 11-19 双向正常（state=1），之后全域退化，说明是 11-19 后上线变更引入。
- 触发条件只是「请求超时」这一随机事件，规模化小额划转可批量吞掉用户现货余额；用户侧无自助回收通道。

## 同族关联（避免重复探索）
- `/v1/future-u/user/balance/fund/transfer` 跨用户划转已证否（`user_and_account_do_not_match` / `same_account_cant_transfer`）。
- `/v1/spot/fund/internal/user/transfer` 已证否（网关 `internal` 关键词守卫 499，双侧零动账）。
- `TRANSFER_005` 是 fund 面账户级划转暂停闸门，已被 stake `/v1/stake/inner-transfer` 绕过（KB#14181），与本条缺陷正交。
- 本条是**同用户内的账务一致性缺陷**，与上面几条"跨用户搬运"是不同问题，别混。

## 证据落盘（原始回包）
- finding 1396：`i19514\i19547_new005_raw_r1..r6.json`、结论 `i19514\NEW005_VERDICT.md`（2026-11-21 01:09–01:26 +08，本机 Windows + python requests）。
- finding 1398：76471189630 的 transfer / spot bills / futures bills / transfer-record 四路对照原始回包（2026-11-21 02:20 +08，同执行机）。
