# GraphQL playerBonusBalanceJournal：dateFrom/dateTo 缺格式校验 → 未捕获 PHP DateTime 异常 500 并原文回显输入

## 0. 结论与定级

- `query playerBonusBalanceJournal(dateFrom: String!, dateTo: String!, limit: Int, offset: Int)` 对两个日期形参**不做业务层格式校验**，非法字符串直接进 PHP `DateTime` 解析器。
- 解析失败以**未捕获异常**形式返回 `HTTP 500`，`errors[].message` **逐字回显用户提交的完整字符串**（引号/花括号/逗号/反斜杠全保留在同一对括号内）。
- 响应里**没有**异常类名、源码绝对路径、内网主机名或拓扑 → 不构成内网信息泄露；不声称 RCE / SQL 注入 / SSRF。
- 危害仅为：①服务端输入校验缺失（非法日期未在业务层拦为 400）；②异常细节以 500 返回并自回显。定 **low**。
- **重要（防止误读）**：该 500 族恰好证明 `dateFrom` 是**按 JSON 值安全转义**后一路传到解析器的（不是拼进内网请求 body 文本）。所以它**否证**了"内网请求体注入（body injection）"假设——两者必须分开读，不能把 500 当作 body injection 证据。

## 1. 前置条件

- 一个**自有普通玩家会话**：`Cookie: paseto=<...>; auth-token=<...>`（`roles=[ROLE_USER,ROLE_PLAYER]` 即可，无需 admin）。
  - 同族注册链见 kb#515；若该租户注册链已关闭（如 kb#565 的 display_name/registration_not_allowed），只能用存量自有会话。
  - 会话过期时错误形态是 `auth.session.unknown`，换新会话即可，不要误判成字段不存在。
- 出口 IP 必须落在目标允许地区，否则边缘直接 `403 / 55B` "does not accept visitors from your region"（换允许地域的出口 sid）。
- 全部只读：只发 query，零 mutation、零写。

## 2. 门禁（4/4 同轮全绿，排除 WAF/边缘伪造页）

```bash
T=https://<target>
curl -s "$T/api/healthz"                                   # 200 / 2B  "ok"
curl -s -X POST "$T/graphql" -H 'Content-Type: application/json' -d '{"query":"{__typename}"}'        # 200 / 31B
curl -s -X POST "$T/graphql" -H 'Content-Type: application/json' -d '{"query":"{__zzNoFieldBody85x}"}' # 400 / 148B Cannot query field
curl -s -X POST "$T/graphql" -H 'Content-Type: application/json' -d '{"query":"{payoutMethods{__typename}}"}' # 无 Cookie → 401 / 167B extensions.category=security
```

会话自证（拿不到 200/120B `roles=[ROLE_USER,ROLE_PLAYER]` 就别往下走）：

```bash
curl -s -X POST "$T/graphql" -H "Cookie: $C" -H 'Content-Type: application/json' \
  -d '{"query":"{user{... on Player{id userName roles login}}}"}'
```

## 3. 基线（必须，用来和 500 区分）

```graphql
query Cal($d1:String!,$d2:String!){
  playerBonusBalanceJournal(dateFrom:$d1,dateTo:$d2,limit:20,offset:0){list{id} hasNextPart}
}
```

```json
{"query":"query Cal($d1:String!,$d2:String!){playerBonusBalanceJournal(dateFrom:$d1,dateTo:$d2,limit:20,offset:0){list{id} hasNextPart}}",
 "variables":{"d1":"2026-10-01T00:00:00Z","d2":"2026-11-10T00:00:00Z"}}
```

期望：`200 / 90B / sha16=bf9876284be153f4` → `{"data":{"j":{"list":[],"hasNextPart":false}}}`（`j` 为该层字段别名/键名，按实际构建为准）。
**空集骨架 90B 必须与 500 响应逐字节可分**——否则无法证明走的是不同代码路径。

另一条阳性对照（说明该 resolver 背后确实有内网 http_client，但与本条无关）：
`limit:-1` → `400 / 184B / sha16=6694b34577ad9b1c`，`http_client.status_error (POST:http://platform-api-proxy/account/player_info_balance/getBalanceJournalEntries)`。

## 4. 漏洞本体：只改 dateFrom 一个变量，6/6 全部 500 且原文回显

同一 query/document，只替换 `variables.d1`（或 `d2`）：

| # | 变量值 | 结果 |
|---|---|---|
| m1 | `2026-01-01T00:00:00Z"`（尾双引号） | `500 / 245B / sha16=111dbe7e055eefe4`<br>`Failed to parse time string (2026-01-01T00:00:00Z") at position 20 ("): Unexpected character` |
| m2 | `2026-01-01T00:00:00Z"}` | `500 / 246B / sha16=6cfebe2af0016db8` |
| m3 | `{"player_id":90844999}` | `500 / 245B / sha16=5d2a089ab27d8fc6` |
| m4 | `2026-01-01T00:00:00Z","limit":1,"x":"` | `500 / 286B / sha16=02095620b3ff6bfc` |
| m5 | `2026-01-01T00:00:00Z\`（尾单反斜杠） | `500 / 237B / sha16=be732dbae95ae696` |
| m6 | `d2 = 2026-11-10T00:00:00Z"},"limit":1,"x":"` | `500 / 287B / sha16=5cc731cfe1c762d1` |

完整请求形如：

```http
POST /graphql HTTP/1.1
Host: <target>
Cookie: paseto=<own>; auth-token=<own>
Content-Type: application/json

{"query":"query Inj($d1:String!,$d2:String!){playerBonusBalanceJournal(dateFrom:$d1,dateTo:$d2,limit:20,offset:0){list{id} hasNextPart}}",
 "variables":{"d1":"2026-01-01T00:00:00Z\"","d2":"2026-11-10T00:00:00Z"}}
```

判据三条一起看：
1. 上述非法值 → **HTTP 500**（不是 400 业务校验码）；
2. `errors[].message` 里 `Failed to parse time string (<你提交的串>) at position N (<该位置字符>)` 内**逐字含完整原文**；
3. 换输入后 `position` 与字符随之变化（m2/m5/m6 各不相同）⇒ 是**真实解析器输出**，不是网关统一模板。

## 5. 阴性对照（证明不是"所有字符串参数都这样"）

同族查询 `paymentHistory(type: TYPE_DEPOSIT, statuses: [String!])`，4 条注入变体（`["x\"y"]` / `["x}"]` / `["x\"],\"player_id\":90844999,\"y\":\""` / `["x\n\"y"]`）：

- 全部 `200 / 67B / sha16=4c176de2b081c475`，与 `statuses: []` 空集骨架**逐字节同形**。
- 注意：该字段实际类型是 `[String!]`，先用 `[String]` 提交会先吃 `400 / 231B` 类型不匹配——这是参数类型门槛，不是本条漏洞。

⇒ 异常族仅存在于 `dateFrom/dateTo`，反证问题属其自身缺少日期格式校验，而非全局错误模板。

## 6. 证伪条件

任一满足则本条不成立/须改写：
- 同样的非法日期返回 **400 业务校验码**而非 500；
- `errors[].message` **不含**用户原文（被脱敏/归一化成固定文案）；
- 确认该 message 是**网关统一模板**且对任意字段都如此（而非该 resolver 的 DateTime 解析器）→ 降级为"通用错误文案"并撤回；可用 m2/m5/m6 的 `position`/字符差异反驳此点。

## 7. 失败时的常见原因

| 现象 | 原因 |
|---|---|
| `401` `extensions.category=security` | Cookie 没带上 / paseto 过期（本接口用 **Cookie paseto**，不是 `X-Paseto` 头） |
| `400 Cannot query field "playerBonusBalanceJournal"` | 该构建/租户没有这个根字段，本条不适用 |
| `400 Unknown argument` / 参数类型错 | 形参名必须是 `dateFrom`/`dateTo`，类型 `String!` |
| `403 / 55B` region | 出口地域不符，换允许地域出口 |
| 200 但不是 JSON，或页面像验证码/拦截页 | 落到 WAF/边缘页；复跑 §2 门禁 |
| 非法值也回 200 / 90B 空集 | 该构建已做格式归一化（或值被静默丢弃）→ 不成立，别硬报 |
| 500 但 message 不含原文 | 已被脱敏包装 → 按 §6 撤销 |

## 8. 纪律

只发主站 `/graphql`；只用自有会话；零 mutation、零写、零真实充值/提现/下单/投注；不主动访问响应里出现的任何内网主机名（`platform-api-proxy` 等仅作字符串记录）。