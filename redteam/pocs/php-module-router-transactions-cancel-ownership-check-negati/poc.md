# /transactions/cancel 订单归属校验有效（阴性）：跨账号取消他人 PENDING 入金单被统一兜底拒绝

## 一、结论（先看这段，别浪费时间）

`POST /api/v1/index.php` 的 `module=/transactions/cancel` **有订单归属校验**：

- B（另一账号的真 token）对 A 的未付款 PENDING 入金单发起取消 → `200 + {"status":"ERROR","data":{"message":"This transaction is already in process, cannot be cancelled."}}`
- **11 秒后** A 用自己的 token 取消**同一条单** → `200/86B SUCCESS`，该单 `PENDING → CANCELLED`
- 同一时间窗、同一条单、唯一变量是**调用者身份** ⇒ 拦截点是**归属门**，不是状态门 / 时效门 / 并发门
- 阳性对照：B 取消**自己的**单 → `SUCCESS`，B 的 token 与 cancel 能力均有效
- 兜底文案对**不存在的 id** 逐字节相同 ⇒ 该拒绝**不是**他人订单存在性 oracle

⇒ 跨账号订单状态机写**不成立**，不能据此把相关 finding 升级为 high。

## 二、前置条件

1. 两个**任务内自建**的独立会员账号 A / B（各持独立 `accessId` + `accessToken`，纯 form body 参数，无 Cookie）。
   - 注意：**重复 login 会踢掉旧 token**。A、B 各做一次 login，之后不要重登，否则前一个 token 失效会造成假阴性。
2. 该租户的 `merchantId`。
3. 该租户的 **module 路由 API Host**（≠ 站点主域；从 `GET /?merchantId=<MID>` 的内联 `var CONFIG` 取）。本例 API Host 为 `richdesign001.com`，站点主域为 `mrwin888.org`。
4. 出网：`curl -sk --noproxy '*' --resolve <API_HOST>:443:<ORIGIN_IP>` + `-H "Host: <API_HOST>"` 直连源站；串行 ≥2.2s（平台代理会改写响应，是最常见假阴性来源）。
5. 一张任意小 PNG 作为 `slip`（建单用，8x8 即可）。

## 三、复现步骤

### Step 0 —— A 建一笔未付款 PENDING 入金单（基线）

```http
POST /api/v1/index.php HTTP/1.1
Host: richdesign001.com
Content-Type: multipart/form-data

module=/transactions/insert
&merchantId=10967
&type=DEPOSIT
&bankId=<bankId>
&bank=<BANK_CODE>
&bankAccountNumber=<acct>
&amount=10
&trxID=<唯一流水号>
&datetime=<YYYY-MM-DD HH:MM:SS>
&accessId=<A_id>
&accessToken=<A_token>
&slip=@slip.png
```

```json
HTTP 200 / 86B
{"status":"SUCCESS","data":null}
```

随后 `module=/users/getAllTransactions&accessId=<A_id>&accessToken=<A_token>` 确认新增一条 `type=DEPOSIT`、`status=PENDING`，记下其 `id`（示例 `17398708819`）。

> 说明：平台对 PENDING 单有约 15 分钟自动置 CANCELLED 的定时任务，因此**必须在建单后的一两分钟内**完成对照，否则会误判成「状态门」。

### Step 1 —— 阴性主判据：B 用自己的真 token 取消 A 的单

```http
POST /api/v1/index.php HTTP/1.1
Host: richdesign001.com
Content-Type: application/x-www-form-urlencoded

module=/transactions/cancel&id=<A_txId>&merchantId=10967&accessId=<B_id>&accessToken=<B_token>&callback=1
```

```json
HTTP 200 / 154B
{"status":"ERROR","data":{"message":"This transaction is already in process, cannot be cancelled."}}
```

### Step 2 —— 决定性对照（缺这一步，结论无效）：A 用自己的 token 取消同一条单

**必须在上一步之后 1 分钟内发**：

```http
POST /api/v1/index.php HTTP/1.1
Host: richdesign001.com
Content-Type: application/x-www-form-urlencoded

module=/transactions/cancel&id=<A_txId>&merchantId=10967&accessId=<A_id>&accessToken=<A_token>&callback=1
```

```json
HTTP 200 / 86B
{"status":"SUCCESS","data":null}
```

回读 `getAllTransactions`：该单逐字段 diff **仅** `status: PENDING → CANCELLED`、`processedDateTime=<该时刻>`、`endDateTime` 同值，其余字段不变。

**判读**：B 被拒后十几秒，该单仍是「可被取消的 PENDING」，且能取消它的正是所有者 A ⇒ **是归属门**。

### Step 3 —— 阳性对照：B 取消自己的单

```http
module=/transactions/cancel&id=<B_txId>&merchantId=10967&accessId=<B_id>&accessToken=<B_token>&callback=1
```

```json
HTTP 200 / 85B
{"status":"SUCCESS","data":null}
```

⇒ 排除「B token 无效 / B 无 cancel 能力 / B 账号异常」这类假阴性解释。

### Step 4 —— 兜底文案不是 oracle

```http
module=/transactions/cancel&id=99999999999&merchantId=10967&accessId=<B_id>&accessToken=<B_token>&callback=1
```

```json
HTTP 200 / 153B
{"status":"ERROR","data":{"message":"This transaction is already in process, cannot be cancelled."}}
```

与 Step 1 **逐字节同一句**（仅 `runTime` 数字不同）⇒ 「不在你的可取消集合内」的统一兜底，**不泄露他人订单是否存在**。不要拿它做订单号枚举。

### Step 5 —— 零资金影响双证

```
module=/users/syncData&merchantId=10967&accessId=<A_id>&accessToken=<A_token>&callback=1
module=/users/syncData&merchantId=10967&accessId=<B_id>&accessToken=<B_token>&callback=1
```

全批建单/取消后：`cash=0`、`lifetimeDeposit=0`、`depCount=null`，两端均无余额变化。
（`wallet/bin` 里可能有 `Free Credit 100` 之类的展示项，`minWithdraw/maxWithdraw` 语义另见提现链条目，不要误读成到账。）

## 四、判据速记

| 观察 | 判读 |
|---|---|
| B 取消 A 的单 → `ERROR "already in process"`，且 1 分钟内 A 取消同单 → `SUCCESS` + 状态真的翻转 | **归属校验有效（阴性）**，勿升级 |
| B 取消 A 的单 → `SUCCESS` 且 A 的单被置 CANCELLED | 跨账号状态机写成立，可升级 high |
| B 取消自己的单也失败 | B token/能力有问题，本轮结论作废，先修对照 |
| 对不存在 id 也回同一句 | 兜底文案，非存在性 oracle |
| 建单后已经超过 ~15 分钟 | 单被平台自动 CANCELLED，会误判成「状态门」，重做 |

## 五、失败 / 假阴性排查

| 现象 | 真实原因 |
|---|---|
| 所有请求回 `Invalid Action!`（~108B） | module 名写错，或打到了站点主域而非该租户 API Host |
| `Invalid Access!` | `accessId`/`accessToken` 缺失或被前置 login 踢掉（A/B 必须各自独立 login 且不重登） |
| A 自己取消也失败 | 单已被平台自动置终态（约 15 分钟），或 `id` 抄错 |
| 响应被改写 / TLS 握手失败 | 走了平台代理，改 `--noproxy '*' --resolve` 直连源站 |
| 两个账号 token 相同 / 互踢 | 同一账号重复 login，或被同账号并发登录挤掉 |
| 200 就当成功 | 该网关 HTTP 恒 200，必须解 `status` 字段（`SUCCESS` / `ERROR`） |

## 六、影响与边界（别夸大）

- **成立**：`/transactions/cancel` 对订单归属做了校验，跨账号取消不成立；且拒绝文案统一，不构成他人订单存在性 oracle。
- **不成立**：跨账号订单状态机写、跨账号拒绝他人入金（DoS）、按错误文案枚举他人订单号。
- **零资金影响**：全批操作后双方 `cash` / `lifetimeDeposit` / `depCount` 均无变化。
- **定级**：本路径为阴性结论，维持相关 finding 的 low，不升级。同网关其他 module 的越权（如 `/transactions/comment` 的跨账号写）另有独立条目，不要互相套用。