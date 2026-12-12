# yuebao/loan 借款服务族 门挂载不一致（siteCode=3723）

## 1. 结论摘要

同一独立借款微服务（响应头 `x-env-go-biz-member-center-v2`）内部，门（身份门 / 服务开关门）是**端点级挂载**而非服务级统一门：

| 端点 | guest（严格无 token）态 | 说明 |
|---|---|---|
| GET `/hall/api/yuebao/loan/setting/get` | 41080 `query error`（`x-env-go-biz-yuebao-server`） | 参数/query 门语义，非身份门 |
| POST `/hall/api/yuebao/loan/user/get` | 6509000002 `借款服务未启用，请联系客服` | 服务级 LOAN_CLOSED 配置门 |
| POST `/hall/api/yuebao/loan/repayment/list` | **code:1 受理**，空列表空汇总 | 零凭据受理（读面未挂门） |
| POST `/hall/api/yuebao/loan/record/list` | **code:1 受理**，totalCount:0 | 同上 |
| POST `/hall/api/yuebao/loan/user/repay` | **9999 参数有误**（直达参数层） | 写面脱离 41080 与 6509000002 |
| POST `/hall/api/yuebao/loan/record/cancel` | **9999 参数有误** | 同上 |
| POST `/hall/api/yuebao/loan/user/loan` | **41080 试玩账号不能领取** | 写面仍被试玩身份门封死 |

即：真正涉及资金入账的 `user/loan` 仍被身份门拦截，**不构成资金下发通道**；`repay` / `record/cancel` 无身份门但被参数层兜住。价值在于「族内/端点级门挂载不一致」这一结构性证据与判据口径，可用于同族其他站点的横向比对。

## 2. 前置条件

1. 同后端网关可达，前缀必须是 `/hall/api/*`（真网关，回 `x-env-go-biz-*` 头）；`/api/*` 是 openresty 404，主站 `/hall/api/*` 可能是 SPA 404。
2. 无需任何账号：A 态 = **严格不带 token 头**，只带 25-header 设备指纹集。
3. chipher 信道参数（写死，不随会话变化）：
   - 算法 AES-128-CBC / PKCS7
   - `K1 = md5(staticToken + md5(staticToken)).slice(2, 18)`，siteCode 3723 实测值 `46233ef7d5e864a0`
   - `IV = 5421698523412578`
   - `content-type: text/plain`，`x-data-mode: chipher`，body 为**裸 base64**
4. 直连目标（`curl --noproxy '*'` / `requests trust_env=False`），不要经抓包代理，避免 25-header 设备集被改写。

## 3. 信道构造与阳性对照

```python
import base64, hashlib, requests
from Crypto.Cipher import AES
from Crypto.Util.Padding import pad, unpad

IV   = b'5421698523412578'
TOK  = '<从 GET /hall/api/gohal/getSysInfo?siteCode=3723 取到的静态游客 token>'
K1   = hashlib.md5((TOK + hashlib.md5(TOK.encode()).hexdigest()).encode()).hexdigest()[2:18].encode()

def enc(obj_json: str) -> str:
    return base64.b64encode(AES.new(K1, AES.MODE_CBC, IV).encrypt(pad(obj_json.encode(), 16))).decode()

def dec(b64: str) -> str:
    return unpad(AES.new(K1, AES.MODE_CBC, IV).decrypt(base64.b64decode(b64)), 16).decode()

H = {'content-type': 'text/plain', 'x-data-mode': 'chipher',
     # 25-header 设备集（设备 UUID / UA / 时区 / 分辨率等，沿用同一设备保持一致）
     }
S = requests.Session(); S.trust_env = False
```

阳性对照（证明信道与 guest 会话真实可用）：

```http
POST /hall/api/member/getFastLogin HTTP/1.1
Host: <同后端网关>
content-type: text/plain
x-data-mode: chipher
token: <static guest token>
[25-header 设备集]

<AES128CBC('{}')>
```
→ `HTTP 200 len=2392 {"code":1,"msg":"返回成功","data":{"session_key":"<uuid>","game_gold":2000,...}}`

## 4. 探测矩阵（全部 A 态，无 token 头）

```http
POST /hall/api/yuebao/loan/repayment/list HTTP/1.1
Host: <同后端网关>
content-type: text/plain
x-data-mode: chipher
[无 token 头]

<AES128CBC({"timeDay":0,"loanRecordStatusList":[],"current":1,"size":20})>
```
→ `200 len=192 {"code":1,"msg":"返回成功","data":{"totalCount":0,"list":[],"summary":{"totalCount":0,"transactionAmountAbs":"0"}}}`

```http
POST /hall/api/yuebao/loan/user/repay HTTP/1.1
...
<AES128CBC({"repayRecordOrderNoList":["PROBE00000000000000"]})>
```
→ `200 len=74 {"errorCode":41089999,"code":9999,"msg":"参数有误"}`（无身份门，直达参数层）

```http
POST /hall/api/yuebao/loan/user/loan HTTP/1.1
...
<AES128CBC({"currentAvailableCreditLimit":"0","currentLoanDays":0,"withdrawPass":"000000","applicationLoanAmount":"0"})>
```
→ `200 len=80 {"errorCode":41080,"code":0,"msg":"试玩账号不能领取"}`（对照组：真实契约仍被身份门拦截）

```http
POST /hall/api/yuebao/loan/user/get HTTP/1.1
...
<AES128CBC({})>
```
→ `200 len=113 {"errorCode":41086509000002,"code":6509000002,"msg":"借款服务未启用，请联系客服"}`

## 5. 前端静态契约（还原依据，7 端点）

来源：`optimized-chunk-home-lazy.*.js` 的 `function No()`（逐字）：

```
GET  /api/yuebao/loan/setting/get   omitKey:['platformType'], token:{type: hasLogined?'loginOnly':'staticOnly'}, oss:{enable:!hasLogined}
POST /api/yuebao/loan/user/get      （无 data）
POST /api/yuebao/loan/repayment/list data:{...e}
POST /api/yuebao/loan/record/list
POST /api/yuebao/loan/user/repay    data:{...e}
POST /api/yuebao/loan/user/loan     data:{...e}, error:{action:'silent'}
POST /api/yuebao/loan/record/cancel
```

真实字段（业务 chunk）：

```js
// RepaymentIndex.*.js —— 还款侧
C = async () => { let t = a.value.map(e => e.loanOrderNo);
                  let [n, r] = await v(de({ repayRecordOrderNoList: t })) }

// LoanIndex.*.js —— 借款侧
s = { currentAvailableCreditLimit: String(_.value), currentLoanDays: v.value,
      withdrawPass: h.value, applicationLoanAmount: String(p.value) }
```

错误码族（同 chunk）：
`RECEIVE_BANNED:6500000001 / LOAN_BANNED:6509000001 / LOAN_CLOSED:6509000002 / LOAN_CANNOT_ATTEMPT:6509000003 / LOAN_REPAY_FAILED:6509000004`
→ 6509000002 属于「借款服务关闭」族，**不是**身份门；41080 才是试玩身份门。

## 6. no-op 受理的确认（关键判据修正）

历史上曾把 repay 的一个 88 字符 base64 响应体记为「密文壳待解」。离线解密后确认：

```
ct  = <88 字符 base64>   # 64 字节
pt  = AES-128-CBC(K1='46233ef7d5e864a0', IV='5421698523412578').decrypt(ct) 去 PKCS7
    = {"code":1,"msg":"返回成功","time":1794199100}
```

结论：**缺真实契约字段时 repay 是 no-op 受理（code:1），不是拒绝**。仅凭 HTTP 200 + code:1 不能判定"成功还款"，必须解出明文核对语义。

## 7. 判据速查

| 观察 | 判定 |
|---|---|
| 200 + `{"code":1,...,"totalCount":0,"list":[]}` | 零凭据受理，但 guest 上下文恒空，**无数据泄露** |
| 200 + `{"errorCode":41089999,"code":9999}` | 到达参数校验层，说明该端点**未挂身份门** |
| 200 + `{"errorCode":41080,"code":0,"msg":"试玩账号不能领取"}` | 试玩身份门生效 |
| 200 + `{"code":6509000002,"msg":"借款服务未启用"}` | LOAN_CLOSED 服务开关门生效 |
| 200 + 88B 密文解出 `{"code":1,"msg":"返回成功"}` | no-op 受理，非业务成功 |

## 8. 失败时的常见原因

- **全部 404 / 552B**：打错前缀。必须是 `/hall/api/*`；`/api/*` 是 openresty。
- **DNS 失败 / 零到达**：HOST 笔误，或走了代理把请求带偏；务必 `--noproxy '*'`，并先跑 `getFastLogin` 阳性对照。
- **响应不是 base64 或解不出明文**：K1 算错（注意是 `md5(token + md5(token))` 后取 `.slice(2,18)`，两次 md5 顺序不能反）、token 不是该站点的静态游客 token、或漏了 `x-data-mode: chipher`。
- **repay 回 41080 / 6509000002**：说明服务端配置与本文不同（该站已启用借款服务或有真实会话），矩阵分叉作废，需重新判定。
- **两 list 回了非空 list**：guest 上下文不应有数据，出现即说明拿到了真实会话或有跨账户越权，升级处理。

## 9. 升级 / 证伪条件

- 证伪：取得真实会员会话，或服务端解除 LOAN_CLOSED 后，同一矩阵分叉不再成立。
- 升级：若 `repay` 对**非本上下文**的 `loanOrderNo` 也回 `code:1` 受理（而不是 9999），则从"门挂载不一致"升级为「跨账户还款 / 单据归属校验缺失」，属可写入的资金链路问题。当前预算只判到格式层 9999，无 oracle。
- 横向：同族其他 siteCode 站点复用同一套 7 端点契约，可把本矩阵当基线快速比对门态差异。

## 10. 硬约束（复现时保持）

金额恒 0、单号全占位随机串、不批量枚举、不产生任何真实借款/还款/划转语义。所有请求逐发落盘原始 body 与 raw 响应，作为证据。