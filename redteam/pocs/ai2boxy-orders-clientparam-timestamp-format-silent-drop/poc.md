# AI Boxy POST /api/orders/：client_param 时间戳格式不校验 → code:0 假成功 + 订单静默不落库

## 0. 一句话
建单接口对 `client_param` 里内嵌的**时间戳位数完全不校验**：只有 **13 位毫秒**（前端 `Date.now()`）形态的订单会真正落库；**10 位秒**、**19 位拼接值**同样返回 `HTTP 200 + code:0`，并照常回吐 `order_id` + `order_access_token` + kyren 支付会话，但该订单**从未写入数据库**。随后用建单原样返回的凭据回读，恒 `code:506`（200/79B）。

即：**创建响应与读侧不一致，订单凭空消失**。这是数据完整性缺陷（medium），也是资金链路的断点——用户拿到"成功"和支付链接，系统里却没有这单。

## 1. 前置条件
| 项 | 要求 |
|---|---|
| 入口 | `https://<TARGET>/api/orders/` → `https://<TARGET>/api/orders/status/`（本实例 `https://www.ai2boxy.com`）|
| 凭据 | **零账号 / 零 Cookie / 零 Authorization**（纯访客语义）|
| 出口 | 本目标**直连出口返回 403 / code:542**，必须走干净代理出口（本次平台代理 62.73.100.119）。出口是否可用会直接决定真假阴性 |
| 输入 | 一个在售 `sku`（本次 `chatgpt-plus-monthly`）+ 其现价分（14500）、自选邮箱（勿用 example.com 等保留域）、自选 `query_password` |
| 合规 | 这是**写面**，每建一单都落真实库；单入口 ≤50 次、≤5 分钟，验证完即停 |
| UA | 桌面 Chrome 系（`Mozilla/5.0 ... Chrome/131.0.0.0 ...`），curl 默认 UA 易被风控分层 |

## 2. 复现：三单对照（同一分钟、同一出口、同邮箱，只改 client_param）

### 2.0 请求模板
```bash
H=https://www.ai2boxy.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sS -k -A "$UA" -X POST "$H/api/orders/" \
  -H 'Content-Type: application/json' \
  -d '{
    "contact_channel":"email",
    "contact_value":"<自选邮箱>",
    "query_password":"<自选口令>",
    "sku":"chatgpt-plus-monthly",
    "payment_type":"alipay",
    "expected_price_cents":14500,
    "client_param":"purchase:chatgpt-plus-monthly:zh:<时间戳>",
    "idempotency_key":"<uuid4>",
    "turnstile_token":""
  }' -w '\n[%{http_code} %{size_download}B]\n'
```

### 2.1 对照组 F：13 位毫秒 —— 唯一落库形态
`client_param = "purchase:chatgpt-plus-monthly:zh:1794430854924"`

```json
HTTP 200 / 896B
{"code":0,"message":"成功","data":{
  "order_id":"13694826101128200736",
  "order_access_token":"cK-ECL27BPHjqg9OAkVb683X2tjCzid7j2kUXt9hSU4",
  "status":"AWAITING_PAYMENT",
  "existing_plan_behavior":"MAY_FAIL"}}
```
随后回读（**这一步才是判据**）：
```bash
curl -sS -k -A "$UA" -X POST "$H/api/orders/status/" \
  -H 'Content-Type: application/json' \
  -d '{"order_id":"13694826101128200736","order_access_token":"cK-ECL27BPHjqg9OAkVb683X2tjCzid7j2kUXt9hSU4"}'
```
```json
HTTP 200 / 732B
{"code":0,"message":"成功","data":{
  "order_id":"13694826101128200736","status":"AWAITING_PAYMENT",
  "payment":{"checkout_token":"https://payment.kyren.io/epay/redirect/order_G3HMmTsAxk7HZ3MrbOVG"}}}
```

### 2.2 实验组 D：10 位秒 —— 回执成功但查无此单
`client_param = "purchase:chatgpt-plus-monthly:zh:1794430628"`

```json
HTTP 200 / 870B
{"code":0,"message":"成功","data":{
  "order_id":"21400838404312391442",
  "order_access_token":"6fRODXgZ_2dJ9rOJKa-Y5crGyhZdz7IfcYYIETnJSvE",
  "status":"AWAITING_PAYMENT",
  "total_amount_cents":14500,
  "reservation_expires_at":1794430929,
  "payment":{"provider":"kyren","session_id":"pay-21400838404312391442"}}}
```
回读（**三次一致**）：
```json
HTTP 200 / 79B
{"code":506,"message":"未找到订单，请检查订单号或联系方式。"}
```
复测时点：t+0s / t+20s / t+3min，全部 79B 逐字相同。

### 2.3 实验组 E：19 位拼接值 —— 同样静默丢弃
`client_param = "purchase:chatgpt-plus-monthly:zh:1794430766785339180"`

```
建单 → HTTP 200 / 870B code:0，order_id=61909025917515400322
status → HTTP 200 / 79B {"code":506,"message":"未找到订单，请检查订单号或联系方式。"}
```

### 2.4 query 侧交叉反证（关键，排除"读键写错"）
```bash
# D 单口令 → 200/91B code:524，D 根本不在该邮箱的结果集中
curl -sS -k -A "$UA" -X POST "$H/api/orders/query/" -H 'Content-Type: application/json' \
  -d '{"contact_channel":"email","contact_value":"<同一邮箱>","query_password":"<D单口令>","requested_at":1794430659}'
# → {"code":524,"message":"查询密码不正确，请检查邮箱和查询密码后重试。"}

# F 单口令 → 200/834B code:0，且只返回 F 单
curl -sS -k -A "$UA" -X POST "$H/api/orders/query/" -H 'Content-Type: application/json' \
  -d '{"contact_channel":"email","contact_value":"<同一邮箱>","query_password":"<F单口令>","requested_at":1794430659}'
# → code:0，data 仅含 13694826101128200736
```

## 3. 判据（缺一不可）
1. **对照组**：13 位毫秒单 → `status` 返回 `code:0`（200/≈732B，`data.payment.checkout_token` 存在）⇒ 接口、出口、邮箱、凭证均正常，读路径可用。
2. **实验组**：10 位秒 / 19 位拼接单 → 建单同样 `code:0` 且回吐完整 `order_id` + `order_access_token` + `session_id`，但 `status` 恒 `code:506`（200/79B），长间隔复测不变。
3. **唯一变量**：两组的 `idempotency_key`、`turnstile_token`、`sku`、`payment_type`、邮箱、金额全部同形或相同，**只有 client_param 的时间戳位数不同**（10/19 vs 13）。
4. **query 反证**：非法单不出现于查询结果集，合法单出现 ⇒ 不是查询键错、不是单一记录写失败、不是出口抖动。
5. 判据落在业务 `code` 与响应长度上，**不看 HTTP 码**（成功与失败分支都是 200）。

## 4. 影响
- **用户侧**：下单页显示成功、给出支付链接/收银台，订单在系统内不存在；支付成功后无法对账、发货、退款与客服追溯。
- **对账侧**：创建回执（有 order_id）与订单表（无记录）口径分裂，属静默数据丢失，日志与账务都无法对齐。
- **支付商侧**：`session_id=pay-<order_id>` 已被创建，但与本地订单脱钩，形成孤立支付会话。

## 5. 与既有条目的边界（必读，避免重复/自相矛盾）
- `kb#27812`（订单建单成功但读路径整体断链·阴性情报）：其建单 body **未包含 client_param**（或非 13 位毫秒形态），其"status 恒 506"极可能与本条同一静默丢弃分支。**引用该结论前必须先用一张 13 位毫秒对照单复核**，不要据此判定"该站读路径整体不可用 / IDOR 入口关闭"。
- `kb#27795`（零鉴权建单）：同样只建单未带合法 client_param，其"写得进、查不出"的描述应理解为**本条的根因表现**，而非两套存储。
- `kb#27905`（query 口令 oracle）：`code:524` = 口令不匹配（可用作 oracle），与本条不冲突；但若目标单本身未落库，query 也永远查不到——做 oracle 前先确认单已落库。

## 6. 失败时的常见原因
1. **漏带 client_param 或位数不对** → 直接走静默丢弃分支，看起来像"接口坏了"。先补一张 13 位毫秒对照单再下结论。
2. **client_param 结构不对**：实测格式为 `purchase:<sku>:<lang>:<13位毫秒>`，只写裸数字或换分隔符可能被另一分支处理，先按原格式对齐。
3. **expected_price_cents 与 SKU 现价不符** → 业务拒绝（非本漏洞），先重新取价。
4. **走代理 / 出口被风控**：本目标直连回 `403` 或体内 `code:542`，会被误判为接口不存在；换干净出口。
5. **只看 HTTP 200 或 code:0 就宣判成功**：必须立刻用返回的 `order_id`+`order_access_token` 打 `status`，落库判据在回读的 `code`。
6. **status 只传 order_id 不传 order_access_token**（或写成 access_token/token）→ 同样 506，容易误判；键名与值都必须原样照抄建单响应。
7. **单条验证就下结论**：至少 1 张 13 位毫秒对照单 + 1~2 张非法形态单 + query 交叉，否则无法排除单条记录写失败。

## 7. 修复方向（供复核）
- 服务端对 `client_param` 做严格 schema 校验（时间戳必须 13 位毫秒、字段数固定），非法输入应返回 4xx，**不得返回 code:0**。
- 建单与 `status`/`query` 必须共用同一事务与同一订单主键，写入失败要回滚并显式报错。
- 建单响应中的 `order_id` / `session_id` 只有在数据库提交成功后才可下发。