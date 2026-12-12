# /hall/api/active/tasks/createTaskInfo：客户端可控 bindType 直接创建任务资格记录（siteCode 2860）

## 一句话结论

该叶的任务类型完全由客户端 `bindType` 决定。**数值枚举 31(DOMAIN)/32(MAIL) 两档都直接回 `code:1` + `data.created:true`**，服务端不校验用户是否真的绑定过域名/邮箱、不校验任何前置动作。字符串枚举 `"domain"` 档则落 handler panic-recover 兜底（41040 + 随机 hex）。

**但它只写 taskInfo 资格记录：`created:true` 不铸奖励行，实测前后四次回读 `unreceiveAwardList` 的 count/id 集合/总额逐字不变。定 low，不是上分链路。**

> 与既有条目 kb#27644（task_save_address 的 actionType 是 PWA 安装态）的关系：那是一条顺带记录「createTaskInfo 在该租户恒回 41040 Operaten Failed」的负向旁注。**本条修正该旁注**——恒 41040 只对字符串枚举档成立；数值枚举 31/32 可成功 created:true（但同样不产生奖励，不影响 kb#27644 的收口结论）。

## 前置条件

1. 同族站群 `/hall/api/*` 真网关（响应带 `x-env-go-biz-active-server-v2: 0`）；**不要打主站前端域**（主站 `/hall/api/*` 回 SPA 404/310B，假阴性）。
2. 一条 **accountType=2 的正式会员会话**：`token: <session_key>` + `uid`。游客/试玩档会被业务层身份码拦。
3. `json_cipher` 信封：`AES-128-CBC / ZeroPadding`，`IV = "5421698523412578"`，`k2 = md5(session_key + str(uid))[:16]`。
4. 固定请求头：`siteCode` / `domain:<主站域>` / `platformType:6` / `x-data-mode: json_cipher` / `x-device: 1-6` / `token:<session_key>`。
5. **必须直连**：`curl -sk --noproxy '*' --http2`（该域对平台代理常 TLS 握手失败，是最常见的整轮假阴性来源）；串行，间隔 ≥2s。

## 复现步骤

### 0) 会话自证（先做，否则无法排除「自己 k2/信道配错」）
```bash
API=https://js.pk177.win ; SC=2860 ; MAIN=pk177.win

# body = {"encryptString": base64(AES-128-CBC-ZeroPadding(k2, "{}"))}
curl -sk --noproxy '*' --http2 -X POST "$API/hall/api/member/v2/user/info" \
  -H "Content-Type: application/json" -H "siteCode: $SC" -H "domain: $MAIN" \
  -H "platformType: 6" -H "x-data-mode: json_cipher" -H "x-device: 1-6" \
  -H "token: <session_key>" \
  -d '{"encryptString":"<AES(k2, "{}")>"}'
```
期望：`HTTP 200 / 341B / x-env-go-biz-member-center-v2: 0`，解密后
`{"code":1,...,"basic":{"username":"<自建账号>","accountType":2,"userStatus":1}}`

### 1) 写前基线：待领奖励清单
```
POST /hall/api/active/unreceiveAwardList
body: {}
```
期望：`HTTP 200 / 5677B`，`data.count = 3`、`data.totalReward = 0`，三条 id 与金额固定（本实例 1.94 / 10 / 2.72），`receiveCondition` 均 `"17,10001,10002"`（17=firstPay 首充门 / 10001=IP 限制 / 10002=同设备限制）。
**记下 id 集合与 count，后面要逐字比对。**

### 2) 阴性对照：字符串枚举档
```
POST /hall/api/active/tasks/createTaskInfo      （头同 0）
body(明文): {"template":1,"bindType":"domain"}
```
实际：`HTTP 200 / 97B / x-env-go-biz-active-server-v2: 0`
```json
{"errorCode":41040,"code":0,"msg":"Operaten Failed(error : <随机hex>)"}
```
⇒ 字符串形态在本叶走不通，落 handler panic-recover 兜底。**这条不是「接口不可用」，只是枚举类型不对**。

### 3) 决定性单变量：数值档 DOMAIN=31
```
POST /hall/api/active/tasks/createTaskInfo      （头同 0，唯一差异 bindType 改为整数）
body(明文): {"template":1,"bindType":31}
```
实际：`HTTP 200 / 129B / x-env-go-biz-active-server-v2: 0`，解密后
```json
{"code":1,"msg":"返回成功","time":<ts>,"data":{"created":true}}
```
⇒ 全程没有任何域名绑定/验证请求，服务端直接创建任务资格记录。

### 4) 重复档：MAIL=32
```
POST /hall/api/active/tasks/createTaskInfo
body(明文): {"template":1,"bindType":32}
```
实际：`HTTP 200 / 129B`，解密逐字同构 `{"code":1,...,"data":{"created":true}}`。
⇒ 两档均成立，排除单次偶然/缓存。

### 5) 写后回读（决定定级的一步，必须做）
```
POST /hall/api/active/unreceiveAwardList   body: {}
```
本实例在「域串后 / 31 后 / tasks/task 后 / 32 后」共四次回读：全部 `HTTP 200 / 5677B`，
`data.count` 恒 = 3、`totalReward` 恒 = 0、id 集合恒为 {30283897458(1.94), 30283897460(10), 30264773910(2.72)}，status=1 / receiveTime=0 不变。
⇒ **`created:true` ≠ 铸奖励行**：无新增 id、无金额、状态不变，三面余额（finance/claim/userInfo、finance/certify/withdrawInfoV3、member/v2/user/info）零变动。

## 判据速记

| 观察 | 含义 |
|---|---|
| 200 / 129B + 解密 `data.created:true` | 服务端零绑定校验直接创建任务资格记录（核心，成立） |
| 200 / 97B + `41040 Operaten Failed(error : <hex>)` | 该 bindType 形态落 handler panic 兜底（换数值枚举即可） |
| 回读 `unreceiveAwardList` count / id 集合 / totalReward 变动 | 升级为发奖链路 → 立即停手，按 high/critical 重开 |
| 404/9B 无 x-env 头 | 该 action 未挂载（结构性未注册，不是安全拦截） |

## 影响边界（严格不放大）

- **成立**：「bindType 客户端可控 + 服务端零校验直接创建任务资格记录」这一状态写缺陷。
- **不成立**：「因此可领奖 / 可加余额」。本族唯一能铸行的仍是 `task_save_address` 的 `actionType:2`（reward=2.72），而其 `receiveCondition` 命中首充门 17，`receiveOne` 未触发，两个动作互不相通。
- 故定 **low**：脏数据/状态位可自助置位，无资金面影响。

## 失败时常见原因

1. 打了主站前端域 → `/hall/api/*` 回 SPA 404/310B；必须打同后端 api_domain（`js.*` 网关）。
2. 走了平台代理 → TLS EOF / 000，整轮全阴性假结论；必须 `--noproxy '*'`。
3. 用了游客/试玩会话 → 业务层身份码拦，看不到 created:true；必须 accountType=2。
4. `k2` 派生错（拼的是 username 而不是 uid）、IV 错、未 ZeroPadding → 解密失败/「参数异常」。
5. 只试了字符串 `"domain"` 就下「接口不可用」结论 → 见步骤 2/3，枚举类型是本叶的关键变量。
6. `token` 头填随机假值 → 网关 410099「当前设备已被登出」；该族部分站点要求整字段删除而非填空。

## 证伪条件

① 若 bindType=31/32 任一回 97B/41040 随机 hex → 「数值枚举可创建」不成立（实测均 129B/created:true，反向）；
② 若任一发后 `unreceiveAwardList` 的 count 或 id 集合变化 → 「不铸奖励行」结论作废（实测四次恒 3，反向）；
③ 若日后 `createTaskInfo` 的 created 记录能与某个非首充门奖励行关联并被 `receiveOne` 消费 → 该 low 需上调。