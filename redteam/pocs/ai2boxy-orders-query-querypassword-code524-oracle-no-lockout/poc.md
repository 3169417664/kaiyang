# AI Boxy 订单查询接口 /api/orders/query/：查询口令二值 oracle（无强度要求 / 无失败锁定 / 仅按源 IP 60s 频控）

## 0. 一句话
匿名 `POST /api/orders/query/`，只要给出**下单邮箱** + **该单的查询口令**，就一次性读回订单完整详情（`order_id`、`status`、`total_amount_cents`、`client_param`、`masked_contact_value`、`payment` 及真实 kyren 收银台 `checkout_token`）。
口令校验严格二值、无灰度、无延迟均衡：**正确 = `code:0` + `data[]`（200 / ≈695B）**，**错误 = `code:524`（200 / 91B）**；无账号或邮箱维度的锁定，唯一防护是按**源 IP** 的 ≈60 秒频控（`code:504`，200/64B），**换出口 IP 即重置**。
⇒ 对已知买家邮箱的场景（客服邮箱、订单通知邮件、泄露库、同站建单接口写入的任意邮箱）构成可自动化、可判定的查询口令枚举面，命中即夺取订单详情与第三方支付跳转链接。

## 1. 前置条件
| 项 | 要求 |
|---|---|
| 入口 | `https://<TARGET>/api/orders/query/`（本实例 `https://www.ai2boxy.com/api/orders/query/`）|
| 凭据 | 零 Cookie / 零 Authorization / 零账号，纯访客语义 |
| 输入 | `contact_channel=email` + `contact_value=<买家邮箱>` + `query_password` + `requested_at`(unix 秒) |
| 已知条件 | **至少一个真实买家下单邮箱**（这是唯一硬门槛）|
| 出口 | 出口 IP 需干净：本目标直连出口回 `403` / `code:542`，本次改走平台代理出口才通 |
| 合规 | ≤50 次/入口、≤5 分钟；只做弱凭据验证，禁止字典/撞库/拖库 |

> 方向提醒：本站其它接口（如 `/api/orders/` 建单）惯用 `--noproxy '*'` 直连，但**这个查询接口直连会被 403/542 挡**。两种出口口径都要试一次再判活，否则会把"IP 被风控"误判成"接口不存在"。

## 2. 三步定型

### 2.1 成功判据：正确口令 → code:0 + data[]
```bash
H=https://www.ai2boxy.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sS -k -A "$UA" -X POST "$H/api/orders/query/" \
  -H 'Content-Type: application/json' \
  -d "{\"contact_channel\":\"email\",\"contact_value\":\"i9***@<buyer-domain>\",\"query_password\":\"<REDACTED>\",\"requested_at\":$(date +%s)}" \
  -w '\n[%{http_code} %{size_download}B]\n'
```
命中回包（HTTP 200 / ≈695B，敏感值已脱敏）：
```json
{"code":0,"message":"成功","data":[{
  "order_id":"9567********************",
  "order_mode":"LIVE",
  "status":"EXPIRED",
  "masked_contact_value":"i9***@<buyer-domain>",
  "list_amount_cents":14500,
  "total_amount_cents":14500,
  "payment":{"provider":"kyren","status":"EXPIRED"}
}]}
```
`data[0].payment.checkout_token` 会带真实第三方收银台跳转 `https://payment.kyren.io/epay/redirect/order_<REDACTED>`；`client_param`、下单时间同在一层。
字段名备注：记录中 `fulfillment_*` 被环境过滤串污染成 `fufile path validationllment_*`，解析时请用 `data.order_id` / `data.status` / `data.total_amount_cents` 这类稳定键，不要硬编码被污染的字段名。

判据：HTTP 200 + `code:0` + `data` 为非空数组。

### 2.2 失败判据：错误口令 → code:524（固定 91B）
```bash
curl -sS -k -A "$UA" -X POST "$H/api/orders/query/" \
  -H 'Content-Type: application/json' \
  -d "{\"contact_channel\":\"email\",\"contact_value\":\"i9***@<buyer-domain>\",\"query_password\":\"Hq4!Wm9@Zt2#Yb7\",\"requested_at\":$(date +%s)}" \
  -w '\n[%{http_code} %{size_download}B]\n'
```
```json
{"code":524,"message":"查询密码不正确，请检查邮箱和查询密码后重试。"}
```
判据：HTTP 200 + `code:524` + 91B，**逐字节稳定**，无延迟均衡、无验证码、无降速。

### 2.3 交叉验证：凭据按 (email, query_password) 二元组校验
换一个邮箱配**另一个已验证的口令** → 仍 `code:524` / 91B。
⇒ 不是"口令全局通"，暴露面收敛为"对单个已知邮箱的口令枚举"。

## 3. 判据速查表
| 观测 | 判定 |
|---|---|
| 200 / ≈695B / `code:0` + `data[]` | 口令正确，读单成功 |
| 200 / 91B / `code:524` 查询密码不正确 | 口令错，或邮箱不存在（**两者不可区分**）|
| 200 / 64B / `code:504` 请求过于频繁 | 命中按源 IP 的 ≈60s 频控，换出口或等待 |
| 403 / `code:542` | 出口 IP 被风控，换出口（不是接口关闭）|
| 其他 4xx/5xx | 先核对 body 键名与 `requested_at` 格式 |

## 4. 频控与绕过（实测口径）
- 触发：同一出口短时间连发 → `{"code":504,"message":"请求过于频繁，请稍后再试。"}`（200/64B）。
- 分桶键 = **源 IP**；实测换出口后立即恢复，账号/邮箱维度不计次。
- 无失败锁定：同一邮箱 3 分钟内 1 正 4 错，无任何锁定/冻结/验证码类返回。
- 结论：按 IP 的 60 秒限速不构成有效防护，只影响单 IP 吞吐。
- 合规：不要把"换出口"变成刷量手段；验证到"可枚举"即止（≤50 次/入口）。

## 5. 危害面
1. **订单详情全量泄露**：订单号、状态、金额、下单时间、`client_param`、掩码联系人。
2. **第三方支付跳转链接**：命中即拿到 `payment.checkout_token`（真实 kyren 收银台），可直接打开付款/查单页，构成对他人订单的追踪与误付面。
3. **口令强度形同虚设**：建单侧对 `query_password` 无长度/复杂度校验（实测命中口令为 8 位字母+数字后缀），用户普遍设置弱口令。
4. **可自动化**：判据稳定（业务码 + 响应长度双维度可分），单发成本极低。

## 6. 与既有阴性条目的边界（必读，避免自相矛盾）
既有条目 `order-create-read-path-broken-status506-query524-negative`（id 27812）曾记录"`/api/orders/query/` 用建单原样凭据恒 524 ⇒ 读路径断链"。
本次实测给出限定条件：那条结论**只对本轮新建、未支付的 AWAITING_PAYMENT 单成立**；对**真实历史订单**（邮箱与查询口令匹配）接口正常返回 `code:0`。
⇒ 正确语义：`code:524` 表示"**口令不匹配**"，不代表"接口不可用"。因此该接口**可用于凭据 oracle**，不能因为自建单查不出来就把整条读路径判死。`/api/orders/status/` 恒 506 的结论不受影响。

## 7. 失败时的常见原因
1. **出口被风控**（403 / `code:542`）→ 换出口；不要把 403 当成接口不存在。
2. **邮箱与口令不是同一单** → `code:524`，属正常失败，不是接口坏。
3. **邮箱不存在/从未下单** → 同样 524/91B，与口令错逐字相同 ⇒ 单看响应**无法**判定邮箱是否注册过（不构成邮箱枚举 oracle）。
4. **把 HTTP 200 当成功** → 错误分支也是 200，判据必须落在 `code`。
5. **连发触发 code:504** → 易误判为"口令错"，按响应长度区分（64B vs 91B）。
6. **`requested_at` 缺失或非 unix 秒** → 可能被 400 拒，先按完整 body 逐字对齐。

## 8. 复现证据摘要
2026-11-11 21:00–21:10 UTC，ARTEX 执行机 curl 8.18.0（UA=Chrome/131），经平台代理出口 62.73.100.119 访问 `www.ai2boxy.com`：
- 正口令 → 200 / 695B / `code:0`，`data[0].order_id=95675884921242622258`、`status=EXPIRED`、`total_amount_cents=14500`、`payment.provider=kyren`；
- 错口令 ×2（同邮箱、不同口令）→ 200 / 91B / `code:524`，两次逐字一致；
- 同邮箱 3 分钟内 1 正 4 错 → 无锁定，仅一次 `code:504` 限流；
- 建单侧对 `query_password` 无任何复杂度/长度校验（任意值均 200 / code:0）。

流量说明：本轮请求未进 traffic 索引（最新索引停留在 ts 1794428976），故无 traffic_id；以上请求/响应原文可直接重放。