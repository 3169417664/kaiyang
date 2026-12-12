# /wps Merchant 头租户隔离不一致：入金校验归属，钱包读/提现写不校验

> 原始 vuln_class：access-control（租户隔离不一致）。归到 auth-bypass 因为本质是归属校验在部分端点缺失。

## 一、前置条件
- 一个真实**自建**会员账号的**裸 token**（`Authorization: <token>`，**不加 `Bearer `**）。本轮载体：账号 58422205 / cid=359206797。
- 该账号**不属于**目标测试租户（本条用 `78HKDF1`，账号实际归属 `78hkdf1`）。
- 提现写面还需要站点自身 `encrypt.js` 的 `{RSA,DES}` 信封 + 当轮 `X-RSA` 模数（`GET /wps/session/key/rsa`）。
- 固定头族：`Merchant: <租户码>` / `Device: web` / `Language: CN`；`curl -s --noproxy '*' -4 -k`，单线程 ≥1.35s。

## 二、四步实测

### 1) 归属否定对照（该族校验生效）
```http
GET /wps/relay/MCSFE_getDepositPaymentChannels
Merchant: 78HKDF1
Authorization: <token>
```
→ `400 / 141B`
```
x-error-code: customer_not_belong_to_merchant
x-module-id: DPSTBAS3
{"success":false,"errorCode":"customer_not_belong_to_merchant","message":"无法验证您的账号信息，请联系客服。 (#1920-kxgfg)"}
```
**正控**：同端点 `Merchant: 78hkdf1` → `200 / 11544B` 完整渠道字典（GCASH/PGMT/USDT，10 条通道，含 vendorId）。
⇒ token 有效；#1920 是真实的租户归属校验，不是鉴权失败。

### 2) 钱包读面：非归属租户下照常回吐
```http
GET /wps/v2/wallets/balance
Merchant: 78HKDF1
Authorization: <token>
```
→ `200 / 332B`
```json
{"success":true,"value":{"balance":[{"accountName":"SAFE_BOX","accountTypeId":2,
 "accountId":1358123986,"availBalance":0,"balance":"0",...}],
 "sumBalance":0,"mainWalletBalance":0,"currency":"CNY","currencySymbol":"¥",
 "customer_id":359206797,...}}
```
同 token 换回 `Merchant: 78hkdf1` → `200 / 332B`，**同一 accountId**，`currency` 变为 HKD。

### 3) 提现写面：非归属租户下未被 #1920 拦截，直达资金业务校验
```http
POST /wps/v2/transaction/withdraw
Merchant: 78HKDF1
Authorization: <token>
Encryption: <{RSA,DES} 信封>
X-RSA: <当轮模数>
Content-Type: application/json

{"value":"<DES 密文>"}      # 明文: {"check":"v2","amount":100,"currency":"HKD","bankCardId":"<自有卡>","password":"<自有密码>"}
```
→ `400 / 96B`
```
x-error-code: account.balance.not.enough
x-module-id: WTHDRW3
{"success":false,"errorCode":"account.balance.not.enough","message":"余额不足 (#368-...)"}
```
v1 `/wps/transaction/withdraw` 在 `78HKDF1` 下亦 `400/96B #368`。

⇒ 加密门、会话门都已通过，直接落到资金业务校验（`WTHDRW3` 模块）——**归属校验不在这两条写面上**。

### 4) 无资金副作用
前后双口径回读 `GET /wps/v2/wallets/balance`：
`78hkdf1` md5 = `c4c5da4e11f3`、`78HKDF1` md5 = `0c06d6fbc467`，均与首读**逐字节同构**（balance=0、sumBalance=0）；无出款单、无订单产生。

## 三、结论与判据
| 端点 | 是否校验 Merchant 归属 | 观测 |
|---|---|---|
| `/wps/relay/MCSFE_getDepositPaymentChannels` | **是** | 非归属租户 → `#1920 customer_not_belong_to_merchant` |
| `/wps/v2/wallets/balance` | **否**（按 accountId 受理） | 非归属租户 → `200` 余额与币种 |
| `/wps/v2/transaction/withdraw`（v2） | **否** | 非归属租户 → `#368` 余额门（已过加密门/会话门） |
| `/wps/transaction/withdraw`（v1） | **否** | 同上 |

**判据**：*同一租户上下文、同一 token*，入金端点回 #1920 而钱包/提现端点正常受理 —— 两边结论相反才成立。
若两边都回 #1920，或钱包/提现也被 401/#1920 拦截，则本结论不成立。

## 四、影响边界（如实定 low）
- 未造成数据越权回吐：返回的是**该 token 自己的** accountId 余额，不是他人数据。
- 未造成资金变动：余额前后逐字节同构，无出款单。
- 真实价值：说明 TCG 网关的**租户维度不是统一鉴权轴**，做同族站点的多租户测试时，入金族的 #1920 阴性不能外推到钱包/提现族。

## 五、失败时的常见原因
1. `Authorization` 加了 `Bearer ` 前缀 → 本族只认裸 token。
2. 用错信封 → 落 `#652 encryption.required`，看起来像"被拦"。
3. 模数过期 → 同样 `#652`；每次实验前重取 `GET /wps/session/key/rsa?t=<ms>`。
4. `Merchant` 码大小写不统一 → 该站对大写与小写走向不同（本测正是靠这一点做差分）。
5. 用没绑卡的账号 → 可能在业务层前就落到卡校验档，掩盖 #368。