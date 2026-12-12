# tg-game-api 数值参数 → 请求悬挂（终态：60s 后 nginx 504）

> 本条覆盖两类取值域，同一根因：参数先被 `Number()` 归一化，校验只看「是不是整数值」，随后进入分页/DB 调用时数值越界抛未捕获异常，响应链断裂；前端 nginx 等待上游 60s 后判超时，返回 `504 Gateway Time-out`（160B）并关闭连接。

> **判据修正（重要）**：早期记录（finding#1071）用 ≤60s 的探针，只观察到 ReadTimeout，写成「0 字节返回、连接永不关闭」。本次用 75s 原始 socket + `curl -m 90` 复核，真实终态是 **60.4~60.6s 后收到 nginx 504/160B、`closed=true`**。原因是观测窗口没有覆盖 nginx 的 60s 上游超时。后续一律以「60.5s 后 504」为准。

## 0. 两类取值域

| 类 | 端点 | 参数 | 触发取值域 | 首次登记 |
|---|---|---|---|---|
| A | `GET /api/wallet/ledger`、`GET /api/me/game-bets` | `limit`（query） | (1,100) 开区间内的**非整数浮点**，如 `20.7` | finding#741 |
| B | `POST /api/games/venue/exit` | `gameId`（JSON body） | **整数值且 ≥2^63**，如 `9223372036854775807`；或 `1e20~1e308` 浮点写法 | finding#1071 / #1206 |

修复口径一致：对所有数值参数（`gameId`/`limit`/`offset`/`amount`）先用 `Number.isSafeInteger()` 判定，越界统一返回 400；响应链外层加 `try/catch` 兜底，避免 60s 悬挂占用连接。

## 1. 前置条件

- 任一带有效会话的普通玩家 JWT（平台开放注册：`POST /api/auth/register` → `POST /api/auth/login`，HS256）。无需任何特权。
- **必须直连**：`curl --noproxy '*'`；Python 用 `requests.Session().trust_env=False`。走本机 mitm 代理会得到 `000` / TLS EOF 的假阴性。
- **客户端超时 ≥70s**（关键）。≤60s 时只能看到 `ReadTimeout`，会误判为「永不返回」——这正是旧判据出错的原因。
- 串行间隔 ≥1.5s。
- 先跑基线：同端点合法 `gameId` 必须返回固定 `200 / 81B` 业务 JSON，否则先排查鉴权/维护门。

## 2. 类 B 复现（主用例）

### 2.1 基线

```bash
T='<自有账号JWT>'; API=https://api.kyyl.top
curl -s --noproxy '*' -m 30 -w '\n[%{http_code} %{size_download}B %{time_total}s]\n' \
  -X POST "$API/api/games/venue/exit" \
  -H "Authorization: Bearer $T" -H 'Content-Type: application/json' \
  -d '{"gameId":1366}'
```

实测：

```
HTTP/2 200 / 81B / 0.89s
{"success":true,"data":{"markedOpenRounds":0,"coTransfer":{"transferred":false}}}
```

### 2.2 触发

```bash
curl -s --noproxy '*' -m 90 -w '\n[%{http_code} %{size_download}B %{time_total}s]\n' \
  -X POST "$API/api/games/venue/exit" \
  -H "Authorization: Bearer $T" -H 'Content-Type: application/json' \
  -d '{"gameId":9223372036854775807}'
```

实测：等待 **60.560s**（`--http2` 为 60.623s）后收到首字节：

```
HTTP/1.1 504 Gateway Time-out
Server: nginx
Content-Length: 160
```

### 2.3 原始 socket 判据（看终态，不看「卡住」）

```python
# 单次 recv 超时 1s，循环直到 75s；记录首字节时间/总字节/是否被对端关闭
# 期望输出：
{"label":"huge-75s","first_byte_ms":60435.4,"total_ms":60435.9,"bytes":527,"closed":true}
# head: HTTP/1.1 504 Gateway Time-out / Server: nginx / Content-Length: 160
```

`bytes=527` = 响应头 + 160B HTML 错误页。`closed=true` 表示 nginx 已主动关闭连接。

### 2.4 双协议复核

`--http1.1` → `504 / 160B / 60.560339s`；`--http2` → `504 / 160B / 60.623506s`。两协议同形，排除单协议栈特例。

## 3. 值域边界（全部间隔 1.6s 串行）

| gameId 取值 | 结果 |
|---|---|
| `1366` / `3602` / `66902` / `2147485014` / `4294968662` | 200 / 81B（<1s） |
| `2147483647`(2^31-1) / `4294967295`(2^32-1) | 200 / 81B（<1s） |
| `9007199254740991`(2^53-1) / `9007199254740992`(2^53) / `9007199254740993`(2^53+1) | 200 / 81B（<1s） |
| `-1` / `-1366` / `1366.5` / `-0.0` / `0.5` / `"abc"` | 400 / 78B `VALIDATION_ERROR`「参数无效」 |
| **`9223372036854775807`(2^63-1) / `1e308`** | **504 / 160B / 60.4~60.6s** |

注意：**触发阈值不是 `Number.isSafeInteger` 的 2^53**——2^53 与 2^53+1 均 200，稳定触发要到 ≥2^63（或 1e20 以上的浮点写法）。推测越界发生在更下游的 DB/BigInt 转换处。不要把「2^53+1 正常」当成没漏洞。

## 4. 门序（匿名 vs 带票）

```bash
curl -s --noproxy '*' -m 10 -X POST "$API/api/games/venue/exit" \
  -H 'Content-Type: application/json' -d '{"gameId":9223372036854775807}'
```

实测：`401 / 77B / 1.41s` `{"success":false,"error":{"code":"UNAUTHORIZED","message":"Missing session"}}`

⇒ 鉴权中间件先执行，悬挂发生在**认证后的业务代码内**，不是 WAF/边缘丢弃。

## 5. 可利用性（核心否定证据，别再按 DoS/伪造入金去推）

用原始 TLS socket 同时打开 N 条悬挂请求（hold 80s），期间用 curl 探测旁路接口：

| 并发数 | 期间 /health | 期间 /api/me | 期间 /api/games/1366 | 结论 |
|---|---|---|---|---|
| 基线 | 中位 619ms | 中位 735ms | 中位 634ms | — |
| 24 | 中位 588ms | 5/5 200，中位 592ms | 中位 591ms | 零降级 |
| 100 | 中位 589ms | 中位 603ms | 中位 622ms | 零降级 |
| 150 | 中位 601ms | 中位 645ms | — | sent=150 / errors=0，零降级 |

- N=400：本机 400 条全部在 TLS 阶段本地失败（`UNEXPECTED_EOF_WHILE_READING` / handshake timeout），属**本机资源耗尽**，不计入目标侧证据。
- 三轮 × 60 条悬挂：每轮期间 `/api/me`、`/api/wallet/deposits?limit=20`、`/api/games?page=1&pageSize=20` 全部 200，中位 594~1849ms 与基线同量级；504 窗口结束后仍正常。
- **资金面零副作用**：`/api/me` → `balanceCents="0"`、`frozenBalanceCents="0"`、`version=0`（悬挂前/中/后逐次一致）；`/api/wallet/ledger?limit=20` → `200/68B {"items":[],"total":0}`；`/api/wallet/deposits?limit=20` → `200/9037B` 历史订单集合不变。
- 该端点响应体只有 `markedOpenRounds` / `coTransfer` 两个只读回显，不触碰 wallet/balance/ledger，前端 bundle 的 `am(n)` 仅在 `Number.isFinite(n) && n>0` 时才发 `{gameId:n}`。

**结论：单请求 60s 慢丢弃，不累积、不拖垮 worker 池、无 5xx、无记账副作用 → 不构成可用性击穿，也不能作为伪造入金/状态机绕过/内部记账直连入口。定 low。**

## 6. 判据（三条同时成立才认定）

1. 同路径、同 token、同分钟：合法 `gameId=1366` 稳定 `200 / 81B`；
2. `gameId=2^63-1`（或 `1e308`）→ **60.4~60.6s 后收到 `504 / 160B`（Server: nginx），随后连接关闭**；客户端超时必须 ≥70s；
3. `2^53-1 / 2^53 / 2^53+1` 与 2^31/2^32 边界仍 `200/81B`，`1366.5 / -1 / "abc"` 为 `400/78B VALIDATION_ERROR` → 排除「所有大数都挂」与「所有非法值都被拒」。

旁证：匿名同 body 快速 `401/77B`（门序正常）；h1/h2 双协议同形。

## 7. 常见失败原因（打不中先查这些）

- **客户端超时 <70s**：只看到 ReadTimeout，误判「永不返回」，也看不到 504 终态。必须 ≥70s 或 raw socket 观察到连接关闭。
- **走了本机 mitm 代理**：得到 `000` / `TLS EOF` 假阴性。必须 `--noproxy '*'` / `trust_env=False`。
- **用了 `1e18` / `2^53+1` 这类「大但仍在安全范围内」的数** → 200，误判为没漏洞。必须 ≥2^63（或 1e20 以上浮点写法）。
- **用了 `1366.5`** → 400「参数无效」，误判为「校验良好」。该端点对非整数有校验，对超范围整数没有。
- **端点被别的门挡住**：如全局财务维护 `503 FINANCE_MAINTENANCE`（120B），先跑基线确认 81B 业务 JSON。
- **不要泛化**：`/api/games?pageSize=20.7&page=1` → 200/4136B 正常；`/api/movies?page=1.5` → 400 `VALIDATION_ERROR`（有校验）。只有走同一套数值处理逻辑的端点才复现。
- **修复特征**：若大整数改为 400 `VALIDATION_ERROR`、或不再出现 60s 悬挂，说明已补 `Number.isSafeInteger`，本条失效。

## 8. 类 A：分页 `limit` 非整数浮点

```bash
# 基线
curl -s --noproxy '*' -w '\n[%{http_code} %{size_download}B]\n' \
  -H "Authorization: Bearer $T" "$API/api/wallet/ledger?limit=20"
# 200 / 68B {"success":true,"data":{"items":[],"total":0,"limit":20,"offset":0}}

# 触发
curl -s --noproxy '*' -m 15 -w '\n[%{http_code} %{size_download}B]\n' \
  -H "Authorization: Bearer $T" "$API/api/wallet/ledger?limit=20.7"
# 15s 内 0 字节、无响应头
```

- 实测触发值：`20.7 / 20.5 / 21.9 / 1.5` 各 3 次全部悬挂；`1.1 / 2.5 / 10.9 / 19.4 / 20.01` 各 1 次全部悬挂。
- 对照全部 200：`20`(68B)、`20.0`(68B)、`0.5`(钳位 1，67B)、`100.1`(钳位 100，69B)。
- 第二端点：`/api/me/game-bets?limit=20.7` → ReadTimeout 8.0s（`limit=20` → 200/46B）；`app.kyyl.top/api/wallet/ledger?limit=20.7` 同样悬挂（双 vhost 同后端）。
- 边界：只有 (1,100) 开区间内的小数值悬挂；整数、≤1、>100 均被正确钳位。
- 类 A 的终态未用 ≥70s 探针复核；按同一条 nginx 链路推测同样会在 60s 后收口为 504，复测时以实际为准。
- 非注入：`changeType` / `excludeGame` 的字符串、布尔、注释、堆叠、时间型载荷全部无响应差分（200/68B、185~214ms），本条不是 SQL 注入。

## 9. 影响与边界（诚实标注上限）

- 单请求可让服务端处理流程占用约 60s（直到 nginx 上游超时收口），并可批量制造悬挂连接。
- 实测 24 / 100 / 150 条并发悬挂期间，旁路业务接口全部 200、延迟与基线同量级、无 5xx；三轮 ×60 条后服务仍正常 → **未造成整体不可用**，定 low。
- 危害上限：低成本连接占用的稳定性缺陷，不足以证明「打瘫服务」，更无资金面收益。

## 10. 溯源

- 类 B 判据修正与可利用性验证：2026-11-10 03:41–03:58Z，验证机 python3.14 原始 TLS socket + curl 8.x `--noproxy '*'` 直连 `https://api.kyyl.top`（157.85.234.46，nginx + Express），身份为本任务自注册自有账号（uid/登录名已脱敏）的 HS256 JWT；全程串行间隔 ≥1.5s、未走代理、未访问第三方。产物：probe1.py~probe8.py、raw75.json。
- 类 B 首次登记：2026-11-09 22:20–22:40Z，python3 `requests`（`trust_env=False`）+ curl，探针 4/4 复现。
- 类 A 首次登记：2026-11-09 14:20–14:45Z，python3.13 `trust_env=False` + 原始 TLS socket，7 个取值 × 3 次复现。