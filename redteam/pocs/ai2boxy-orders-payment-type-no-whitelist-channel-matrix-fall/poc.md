# AI Boxy POST /api/orders/：payment_type 无白名单 + fallback 假成功死单 + 真实通道矩阵与 provider 解耦

## 0. 一句话

服务端对建单参数 `payment_type` **没有任何白名单/枚举校验**：未知值 `zz-unknown` 与空串 `""` 均返回 `HTTP 200 / code:0` 并下发 `order_id` + 订单访问令牌，但走的是 **fallback 分支**——支付链接指向**已摘除的站内路由** `/payment/checkout/<token>`（404），订单也**从不落库**（status 恒 `code:506`、query 恒 `code:524`）。

同时实测：响应里的 `payment.provider` **恒为常量 `kyren`**，与真实收单通道**解耦**；真实通道由 `checkout_type` + `checkout_token` 决定。除 kyren epay 外，存在**第二收单通道 allinpay**（wxpay → payh5 网页；paynow → SG.PAYNOW EMVCo 二维码）。

---

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 入口 | `POST https://<TARGET>/api/orders/`（本实例 `https://www.ai2boxy.com`） |
| 凭据 | **零账号 / 零 Cookie / 零 Authorization / 零 turnstile token** |
| 契约 | 必须给**完整 body**：`contact_channel` + `contact_value` + `query_password` + `sku` + `payment_type` + `expected_price_cents` + `turnstile_token:""` + `idempotency_key`(uuid4) + `client_param`(`purchase:<sku>:<lang>:<13 位毫秒>`) |
| 输入 | 一个在售 SKU 与其现价（实测 `chatgpt-plus-monthly` = 14500 分）、一个自控邮箱（勿用 `example.com` 等保留域） |
| 网络 | 出口必须是**干净 IP**。本目标存在**出口 IP 级风控**：命中时所有订单请求统一 `403 / {"code":542}`；换出口后同一请求立即恢复。curl 建议 `-k --noproxy '*'`，UA 用桌面 Chrome |
| 合规 | 这是**写面**，每单都落真实业务库。单入口 ≤50 次、≤5 分钟，验证完即停；**不真实支付**，第三方域只记录 `checkout_token` 字符串，**不建连** |

> ⚠️ 完整契约是前提。缺 `idempotency_key` 或 `client_param` 非 13 位毫秒，本身就会走「成功但查无此单」的另一条分支（见 §7 与 kb#27907 / kb#27977），会让本条的结论失去归因。

---

## 2. 健康基线（不通过就不要往下判）

建一张 `payment_type="alipay"` 的完整契约单，并**立刻回读**：

```bash
H=https://www.ai2boxy.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
MS=$(python3 -c 'import time;print(int(time.time()*1000))')
UUID=$(python3 -c 'import uuid;print(uuid.uuid4())')

curl -sS -k -A "$UA" -X POST "$H/api/orders/" \
  -H 'Content-Type: application/json' -H "Origin: $H" \
  --data "{\"contact_channel\":\"email\",\"contact_value\":\"<自控邮箱>\",\"query_password\":\"<自选口令>\",\"sku\":\"chatgpt-plus-monthly\",\"payment_type\":\"alipay\",\"expected_price_cents\":14500,\"turnstile_token\":\"\",\"idempotency_key\":\"$UUID\",\"client_param\":\"purchase:chatgpt-plus-monthly:zh:$MS\"}"
```

```bash
curl -sS -k -A "$UA" -X POST "$H/api/orders/status/" \
  -H 'Content-Type: application/json' -H "Origin: $H" \
  --data "{\"order_id\":\"<ORDER_ID>\",\"order_access_token\":\"<ORDER_ACCESS_TOKEN>\",\"requested_at\":$(date +%s)}"
```

基线判据：
- 建单 `HTTP 200 / code:0`，`data.order_id` 20 位数字、`order_access_token` 43 字符 base64url、`status=AWAITING_PAYMENT`、`order_mode=LIVE`；
- **status 回读必须 `200 / code:0`（约 700+ B）且含 `data.payment.checkout_token`**。这一步不通过 = 读路径或出口有问题，后面的 506 不能归因于 payment_type。

若手上已有历史单（如 EXPIRED 状态），也可直接用它做基线：`status` 应答 `200 / 423B / code:0 / status=EXPIRED / payment.provider=kyren / checkout_type=redirect / checkout_token=https://payment.kyren.io/epay/redirect/order_<x>`——证明**读面健康**，后续建单应答不是降级窗口产物。

---

## 3. 五组串行建单矩阵（间隔 ≥3s，不并发）

同一出口、同一邮箱、同一 SKU、同一金额、同一完整契约，**唯一变量 = payment_type**。

| # | payment_type | 建单应答 | 落库？ | checkout_token 指向 |
|---|---|---|---|---|
| ① | `alipay`（对照） | 200 / code:0 / AWAITING_PAYMENT | ✅ status code:0，query 命中 | `https://payment.kyren.io/epay/redirect/order_<x>`（第三方域名） |
| ② | `wxpay` | 200 / code:0 / AWAITING_PAYMENT | ✅ status code:0，query 命中 | `https://oats.allinpay.com/payh5/pay/branchIndex?orderNo=<x>`（第三方域名） |
| ③ | `paynow` | 200 / code:0 / AWAITING_PAYMENT | ✅ status code:0，query 命中 | 172 字符 **EMVCo 字符串**（不是 URL，见 §6） |
| ④ | `zz-unknown` | 200 / code:0 / AWAITING_PAYMENT | ❌ status `code:506`、query `code:524` | `https://<TARGET>/payment/checkout/<token>`（**站内**） |
| ⑤ | `""`（空串） | 200 / code:0 / AWAITING_PAYMENT | ❌ status `code:506`、query `code:524` | `https://<TARGET>/payment/checkout/<token>`（**站内**） |

### 请求模板（把 payment_type 换掉即可）

```bash
curl -sS -k -A "$UA" -X POST "$H/api/orders/" \
  -H 'Content-Type: application/json' -H "Origin: $H" \
  --data "{\"contact_channel\":\"email\",\"contact_value\":\"<自控邮箱>\",\"query_password\":\"<自选口令>\",\"sku\":\"chatgpt-plus-monthly\",\"payment_type\":\"<alipay|wxpay|paynow|zz-unknown|>\",\"expected_price_cents\":14500,\"turnstile_token\":\"\",\"idempotency_key\":\"$UUID\",\"client_param\":\"purchase:chatgpt-plus-monthly:zh:$MS\"}"
```

### 回包形态（④/⑤ 的 fallback 长这样）

```json
{"code":0,"message":"成功","data":{
  "order_id":"<20 位数字>",
  "token":"<43 字符 base64url>",
  "status":"AWAITING_PAYMENT",
  "payment":{
    "provider":"kyren",
    "checkout_type":"redirect",
    "checkout_token":"https://<TARGET>/payment/checkout/<43 字符 token>"
  },
  "risk":{"captcha_mode":"cap"}
}}
```

真实分支（①②③）同结构的差异点：
- `payment.checkout_token` 是**第三方域 URL 或 EMVCo 串**，绝不是本站 `/payment/checkout/*`；
- `risk.captcha_mode = "disabled"`（fallback 分支是 `"cap"`）；
- 有 `order_mode=LIVE`、`session_id=pay-<order_id>`、`total_amount_cents` 等字段，fallback 回显缺 `existing_plan_behavior` 键。

> 字段名备注：原始采集记录中「发货模式」字段名被污染（形如 `...llment_mode` 的乱码键），值 `CDK_AUTO`。复现时以目标实际返回为准，**不要硬编码这个字段名做解析**，用 `data.order_id` / `data.status` / `data.payment.checkout_token` 等稳定键。

---

## 4. fallback 死链复核（只读 GET，仅本域）

拿 ④/⑤ 单回显的 `checkout_token` 直接取（apex 与 www 各试一组）：

```bash
curl -sS -k -A "$UA" -o /dev/null -w '%{http_code} %{size_download}B\n' "https://www.ai2boxy.com/payment/checkout/<TOKEN>/"
curl -sS -k -A "$UA" -o /dev/null -w '%{http_code} %{size_download}B\n' "https://www.ai2boxy.com/payment/checkout/<TOKEN>"     # 无斜杠
```

实测：

| 形态 | 结果 |
|---|---|
| 带斜杠 `/payment/checkout/<token>/` | `404 / 796B / content-type: text/html`，响应头 `x-matched-path: /[locale]/[...notFound]` |
| 无斜杠 `/payment/checkout/<token>` | `308`，`location` = 同路径补斜杠（再落到上面的 404） |

结论：fallback 分支下发的支付链接指向**已摘除的站内收银路由**，买家付款路径不可达。

---

## 5. 判据（缺一不可）

1. **基线成立**：`alipay` 对照单建单 `code:0`，且 `status` 回读 `code:0` 含 `checkout_token` ⇒ 接口、出口、邮箱、契约、读路径全部正常。
2. **无白名单**：`zz-unknown` 与 `""` 同样 `HTTP 200 + code:0`，且回吐 `order_id`（20 位）+ 订单访问令牌（43 字符）+ `status=AWAITING_PAYMENT` ⇒ 服务端对 payment_type **零枚举校验**（不是 4xx 拒绝）。
3. **落入 fallback**：这两组的 `checkout_token` 是**本站** `/payment/checkout/<token>`，而真实分支是第三方域/EMVCo 串。
4. **链接不可用**：该站内 URL 带斜杠 `404` 且 `x-matched-path=/[locale]/[...notFound]`；无斜杠 `308` 补斜杠。
5. **订单不落库**：用建单**原样**返回的 `order_id` + token 打 `status` → `200/83B {"code":506,"message":"未找到订单，请检查订单号或联系方式。"}`；用同邮箱+同口令打 `query` → `200/89B {"code":524}`。多次复测（t+0 / t+10min 级别）不变。
6. **归因唯一变量**：五组除 payment_type 外全部同形（同出口、同邮箱、同 SKU、同金额、同 `idempotency_key` 形态、同 13 位毫秒 `client_param`、`turnstile_token=""`）⇒ 差异只能由 payment_type 解释。
7. **不要用 provider 判通道**：五组的 `payment.provider` **全是 `kyren`**，包括真实走 allinpay 的 wxpay/paynow。

---

## 6. 真实通道矩阵（本轮唯一真实增量）

| payment_type | checkout_type | checkout_token 形态 | 实际收单方 |
|---|---|---|---|
| `alipay` | `redirect` | `https://payment.kyren.io/epay/redirect/order_<22 位>` | kyren epay（→ Alipay Plus 跨境） |
| `wxpay` | `qrcode` | `https://oats.allinpay.com/payh5/pay/branchIndex?orderNo=<16 位>` | **allinpay** 网页收银 |
| `paynow` | `qrcode` | 172 字符 EMVCo 串（非 URL） | **allinpay / SG.PAYNOW** |
| 未知值 / 空串 | `redirect` | `https://<TARGET>/payment/checkout/<token>` | 无（fallback 死链） |

### paynow 二维码要素（EMVCo TLV 解读）

```
00=01
26-00=SG.PAYNOW
26-01=2
26-02=201731166R728          # allinpay 的 SG UEN
26-03=0
26-04=20261112074716         # 有效期
52=0000  53=702
54=27.83                     # 金额（SGD 口径，非 CNY 分）
58=SG
59=ALLINPAY MERCHANT SERVICE
60=Singapore
62-01=2026111269536878       # 渠道侧流水
63=1202                      # CRC
```

> 金额口径提示：下单 `total_amount_cents=14500`（CNY），QR 的 `54` 域为 `27.83`。两者**币种口径不同**（SG.PAYNOW 为 SGD），不要直接当成「金额不一致/金额篡改」缺陷；本条不对此下结论。

---

## 7. 失败时的常见原因（按踩坑频率排序）

1. **出口被 IP 级风控**：所有订单请求统一 `403 / {"code":542}`。判别法：换一条出口后，**同一条历史健康单**立刻恢复 `200/423B/code:0`，而 fallback 单仍是 `506/524` ⇒ 542 是出口风控，**不是业务下线**。不要在此状态下下结论。
2. **契约不完整**：漏 `idempotency_key` / `turnstile_token:""`，或 `client_param` 时间戳不是 13 位毫秒 → 命中「建单成功但订单静默丢弃」的另一条分支，同样是 506。**这正是必须带完整契约的原因**，否则无法把 506 归因到 payment_type。
3. **paynow 偶发 502**：首次建单可能返回 `502` 且带 `retry-after: 60`（边缘抖动）；按提示等待后**用同一 body 重试**即成功，不要当成通道不可用。
4. **价格不符**：`expected_price_cents` 必须等于 SKU 现价（本次 14500）。SKU 调价/下架后先重新取价。
5. **只看 HTTP 码**：成功与失败分支都是 `200`。判据必须落在体内 `code`（0 vs 506/524/542）与响应长度上。
6. **把 `provider` 当通道判据**：它恒为 `kyren`，会得出「只有 kyren 一条通道」的错误结论。
7. **把站内 checkout 404 当成接口关闭**：404 恰恰是 fallback 分支自身的产物；真实分支给的是第三方 URL / QR 串。
8. **在 506 上继续挖 IDOR**：fallback 单从未落库，查不到属预期，不代表读路径整体关闭（真实单可读）。

---

## 8. 边界与不宣称

- **未真实付款**：所有分支均停在 `AWAITING_PAYMENT`，未取得支付后的 `delivery` / `cdk` / 发货字段，**不构成资金已下发**。
- 第三方域（`payment.kyren.io`、`oats.allinpay.com`）本轮**只记录字符串，未建连**。
- fallback 的 `506/524` 只说明**该单未落库**，不能外推为「任意订单不可读」。
- 未验证 `payment_type` 大小写/数组/对象等类型混淆变体；未验证未知值是否影响后续库存或对账口径之外的状态机。

---

## 9. 影响

- **买家侧**：页面显示下单成功并给出支付链接，但链接 404、订单查不到 → 无法支付、无法查询、无法发货，只能走客服。
- **对账侧**：建单回执（有 order_id/令牌/支付会话）与订单表（无记录）口径分裂，属静默数据丢失。
- **通道侧**：`payment_type` 是客户端可控的通道选择键且无枚举约束，未知值不被拒绝而是静默落入未完成的分支——后续新增/下线通道时极易产出大量死单。
- **可观测性**：`provider` 字段与实际收单方脱钩，仅靠该字段做通道统计/风控会失真。

---

## 10. 修复方向（供复核）

1. 对 `payment_type` 建立**服务端枚举白名单**，未知值/空值直接 `4xx` 拒绝，禁止进入 fallback。
2. fallback 分支要么补齐可用的站内收银页，要么显式报错；**不得返回 `code:0`**。
3. 建单 `code:0` 必须以「订单已提交数据库」为前提，写入失败要回滚并显式报错。
4. `payment.provider` 改为按真实通道动态回填（kyren / allinpay），不要写死常量。
5. 建单与 `status`/`query` 共用同一订单主键与归属校验。

---

## 11. 与既有条目的边界（避免误引）

- **kb#27795**（零鉴权建单）：证明建单无鉴权、回吐订单令牌与 kyren 会话；未覆盖 payment_type 维度。
- **kb#27907**（client_param 时间戳格式）：证明非法时间戳 → 静默丢单；本条五组**全部使用合法 13 位毫秒**，故 506 不能归于该原因。
- **kb#27977**（完整契约落库 + kyren 收银台商户凭证）：本条复用其「完整契约」前提，增量在 payment_type 与 allinpay 通道。
- **kb#27905**（query 口令 oracle）：`code:524` 在本条里被用作「该单不存在」的交叉反证。
- **kb#27812**（读路径整体断链·阴性）：该结论建立在无合法 client_param 的建单上；本条用 13 位毫秒对照单证明**真实通道的单是可读的**。