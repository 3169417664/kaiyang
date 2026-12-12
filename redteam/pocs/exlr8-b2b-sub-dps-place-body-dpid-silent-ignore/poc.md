# eXlr8 B2B POST /v1/orders/b2b/sub-dps/place：body.dpID 无归属校验（静默忽略）

## 一句话结论

`POST /v1/orders/b2b/sub-dps/place` 只认 `draftOrderID`（必须是调用者自己的 draft），**完全不校验 body.dpID**：
把 dpID 填成与调用方无父子关系、也与该 draft 无关的第三方 root DP，服务端仍返回
`200 {"message":"Order placed successfully","orderID":"..."}` —— 无 403、无 ILLEGAL/INVALID dpID 报错，
该参数被**静默丢弃**。订单归属、扣款、发券全部落在 draft 方（= 调用者 JWT 的 dpId）。

⇒ 这是**入参校验缺失（low）**，不是跨租户资金/发卡授权缺失。
「把第三方 dpID 塞进 body.dpID，让别人付钱 / 让别人拿券」的路线已实测证否，**不要重复验证**。
本条主要作为**判据与影响边界记录**使用。

## 前置条件

1. 一枚 stage 侧角色为 `SUB_DP_ADMIN`（或 `DP_ADMIN_WITH_SUB_DP`）的 B2B Bearer：
   `POST /v1/users/b2b/login`，body `{"email":"<自持账号>","password":"<REDACTED>"}`；
   JWT payload 的 `dpId` 即调用方主体，也是 draft 归属方。
2. 该 dpId 目录下至少 1 个有库存的最小面额券型变体（记下 `variantID`）。
3. 一个**无父子关系**的第三方 root DP 的 dpID 作对照（只用于填参数，不需要其 token）：
   `GET /v1/delivery-partners?limit=200&nextCursor=...` 翻页，挑 `parentDpID=""`、`dpDepth=0`，
   且**不在**调用方 `dpAncestryChain` 里的那条。
4. **必须直连**：`python http.client`（`verify=False, trust_env=False`）或 `curl --noproxy '*'`。
   本机/平台 mitm 代理与该主机的 TLS 握手会失败，走代理 = 全阴性假结论（本条最常见的误判）。
5. 先记对照基线：第三方 DP 的钱包余额与调用方钱包流水。

## 调用契约（实测）

```
Authorization: Bearer <调用方自己的 B2B JWT>
storeId: <store-slug>
Content-Type: application/json
```

- 建 draft：`PUT /v1/cart/b2b`，body `{"dpID":"<自己的 dpId>","type":"B2B","lineItems":[{"variantID":"<VAR-...>","quantity":1}]}`
  → 200，返回 `draftOrderID` / `totalAmount` / `status=OPEN` / `dpAncestryChain`。**draft 阶段不扣款。**
- 投单：`POST /v1/orders/b2b/sub-dps/place`，body `{"draftOrderID":"<上一步>","dpID":"<任意 dpId>"}`
- 读单：`GET /v1/orders/b2b/delivery-partners/<dpID>/<orderID>`
- 资金：`GET /v1/delivery-partners/<dpID>/wallet/balance` 与 `.../wallet/transactions?limit=8`

## 复现步骤

### S0 基线

```http
GET /v1/delivery-partners/<第三方DP>/wallet/balance
Authorization: Bearer <第三方DP 自身 token 或超管 token>
storeId: <store-slug>
```
→ 200 `[{"walletID":"<uuid>","currency":"INR","balance":904584.8}]`  ← 记下，作为「是否被扣款」的对照。

### S1 建合法自有 draft（唯一前置条件）

```http
PUT /v1/cart/b2b
Authorization: Bearer <调用方 JWT>
storeId: <store-slug>

{"dpID":"<自己的 dpId>","type":"B2B","lineItems":[{"variantID":"<VAR-...>","quantity":1}]}
```
→ 200 / 707B
`{"draftOrderID":"ORDIN...","dpID":"<自己的 dpId>","totalAmount":500,"status":"OPEN","dpAncestryChain":["<父DP>"],"lineItems":[{"variantName":"...","price":500,"allocatedQty":1}]}`

### S2 决定性一发：place 时把 body.dpID 换成第三方 DP

```http
POST /v1/orders/b2b/sub-dps/place
Authorization: Bearer <调用方 JWT>
storeId: <store-slug>

{"draftOrderID":"ORDIN...","dpID":"<第三方 root DP>"}
```
→ **200 / 73B** `{"message":"Order placed successfully","orderID":"ORDIN..."}`
⇒ 无 403、无 ILLEGAL/INVALID dpID、无任何校验报错 —— `body.dpID` 未被任何归属逻辑采纳。

### S3 三列表核对（判据核心）

| 维度 | 实测落点 |
|---|---|
| 谁授权 | 调用方自己的 Bearer（JWT dpId = draft 方） |
| 谁被扣款 | draft 方自己的 CREDIT_LINE（如 10000→9500，DEBIT 500，referenceID=`SUB_DP_PURCHASE_<dpId>_<orderID>`） |
| 谁拿券 | draft 方（本次 `vouchers:null` 尚未生成，但 lineItems 全挂在 draft 方订单上） |
| 第三方 DP | 钱包余额成单前后**逐字节相同**；未获券；读该 orderID → 403 `{"error":"Action not allowed","errCode":"FORBIDDEN"}` |

```http
GET /v1/orders/b2b/delivery-partners/<自己的 dpId>/<orderID>      → 200，dpID=<自己的 dpId>，status=CONFIRMED，totalAmount=500
GET /v1/orders/b2b/delivery-partners/<第三方 dpId>/<orderID>      → 403/103B FORBIDDEN（订单按 dpID 正确隔离）
GET /v1/delivery-partners/<第三方 dpId>/wallet/balance            → 与 S0 一致
GET /v1/delivery-partners/<自己的 dpId>/wallet/transactions?limit=8 → 新增 1 笔 DEBIT，accountType=CREDIT_LINE
```

### S4 一级闸门矩阵（解释「为什么造不出跨主体 draft」）

用不存在变体 `VAR-zz...` 作探针打 `PUT /v1/cart/b2b`，只改 `body.dpID`：

- caller = 自己，body.dpID = 自己 → **404 RECORD_NOT_FOUND**（已过动作级校验，只差变体不存在）
- caller = 自己，body.dpID = 他人 / 第三方 / 随机 UUID → **403 FORBIDDEN**（无差别同形）
- caller = 对 cart 无写权限的角色（如 root DP）→ 任何 dpID 都 403

⇒ **draft 创建层是对 body.dpID 做「必须等于 JWT dpId」的强归属校验**，缺陷只存在于 place 层。
这也解释了为什么 place 层忽略 dpID 无害：能进 place 的 draft 必然已属调用者本人。

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| TLS 握手失败 / 000 / 全阴性 | 走了本机 mitmproxy，必须 `trust_env=False` 或 `curl --noproxy '*'` |
| 401 / 103B | Bearer 过期（JWT TTL 约 1h）；每轮前重登 |
| place 返回 4xx/ILLEGAL dpID | 目标版本已补该缺陷，或打到的是另一套实现（先复核 404/403 基线语义） |
| 403 逐字节同形 | 用的是他人 dpID 建 draft —— 本就该 403（见 S4），不是缺陷 |
| 扣款落在第三方 | 结论需重写：说明该版本真的采信 body.dpID，属越权扣款（当前环境不成立） |

## 影响边界（不超卖）

- 已证实：place 接受并静默丢弃与 draft 归属不一致的 body.dpID；无异常、无告警。
- 已证否：跨租户资金扣押、跨租户发卡、订单级越权读（订单读面按 dpID 严格隔离）。
- 未取证（开放问题）：若下游 webhook / 履约调度 / 报表按**请求体** dpID 分发，存在订单错配或数据串租的可能；
  需在履约链路取证后才能定性，**本条不作结论**。

## 证伪条件

- place 对不匹配的 body.dpID 返回 4xx（403/400 + 明确 errCode）⇒ 缺陷不存在；
- 第三方 DP 钱包出现对应 DEBIT 或其券包出现该单券 ⇒ 升级为越权，本条影响边界推翻。