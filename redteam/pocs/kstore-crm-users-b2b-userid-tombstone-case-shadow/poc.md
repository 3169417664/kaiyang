# KStore CRM PUT /v1/users/b2b 的 userID 永久墓碑与大小写影子主体

## 一句话

`PUT /v1/users/b2b` 对「曾经存在、已被 DELETE 的 userID」永久返回 `500 | 285B`（`failed to create or update user` / `INTERNAL_SERVER_ERROR`），对全新 UUID 正常 `200 | 336B`；DELETE 写入不可逆墓碑，该主键空间一次性消耗不可回收。且 userID 大小写敏感、不继承 b2c 身份：同一 UUID 的大写变体可 200 建行并铸出 userID claim 逐字大写的 JWT，但 `GET /v1/users/b2c/me` 404、`vouchers/my` 200 空包 —— 两者并存为互不相通的两个 b2b 主体。

## 前置条件

- stage 环境（未验证生产是否同构）。
- 一枚可调用 `PUT /v1/users/b2b` 的 SUPER_ADMIN Bearer（payload `dpId="*"` / `cpId="*"`；取法见同族弱凭据 + 2FA TOFU 条目，本条只当已知前提）。
- 写面请求头：`storeId: <store-slug>`（必带，缺了 401|103）、`Source: website`、`Content-Type: application/json`。
- 一个自持可收信邮箱（用于开户信临时口令 / 邮件 OTP）。
- 全程 `python http.client(verify=False, trust_env=False)` 直连（绕本机 mitmproxy；走代理会改写响应造成假阴性）。

## 复现步骤

### 0) 阳性基线：全新 userID 首次写入成功

```http
PUT /v1/users/b2b
Authorization: Bearer <SUPER_ADMIN>
storeId: <store-slug>
Source: website
Content-Type: application/json

{"userID":"<fresh-uuid>","email":"<own-mail-1>","role":"INTEGRATED_DP_OPERATOR","associatedDpID":"<valid-dp-id>"}
```

期望：`200 | 336B`，回显 `userid` 与请求逐字相等、`createdat` 有值 —— 证明端点与权限正常。

### 1) 删除该 userID

```http
DELETE /v1/users/b2b/<fresh-uuid>
Authorization: Bearer <SUPER_ADMIN>
storeId: <store-slug>
Source: website
```

期望：`200 | 40B` `{"message":"User deleted successfully"}`。

### 2) 同 userID 重建（核心判据）

```http
PUT /v1/users/b2b        （body 同上，仅换新邮箱）
```

实测：`500 | 285B`

```json
{"error":"failed to create or update user: Code: 500, Message: {\"errCode\":\"INTERNAL_SERVER_ERROR\",\"error\":\"An internal error occurred\",\"requestId\":\"...\"}","errCode":"INTERNAL_SERVER_ERROR","requestId":"..."}
```

连续重试 3 次 → 3/3 全 `500 | 285B`，`requestId` 各异 ⇒ 持久状态，不是瞬时抖动。

### 3) 阴性对照：换另一个全新 UUID

期望：`200 | 336B`（同批多个全新 UUID 均应 200）。若新 UUID 也 500，说明是接口整体故障或权限不足，不能归因于墓碑。

### 4) 对真实 b2c 主体的同形复现（可选加固）

对一条曾存在后被删除的真实 b2c 主体同 UUID，逐个变体测试：

- fresh 邮箱 + `INTEGRATED_DP_OPERATOR` + 正常 `associatedDpID` → `500 | 285B`
- `associatedDpID` 填 userID 自身 → `500 | 285B`
- 仅 `{userID,email}`（省略 role/dp）→ `500 | 285B`（内层 403 FORBIDDEN 被外层包成 500）
- 路径段用 UPPER / 花括号 / 尾随空格三种变体 → 均 `500 | 285B`
- DELETE 掉同名 UPPER 行后立即重投小写 → 仍 `500 | 285B`

⇒ 墓碑按**规范化后的同一键**生效，不是并发占用或大小写分行导致。

### 5) 大小写影子主体

```http
PUT /v1/users/b2b
{"userID":"<同一 UUID 的大写变体>","email":"<own-mail-2>","role":"INTEGRATED_DP_OPERATOR","associatedDpID":"<valid-dp-id>"}
```

期望：`200 | 330B`。

随后走完整登录链：

```text
开户信 Temporary Password → POST /v1/users/b2b/login → 邮件 8 位 OTP → POST /v1/users/b2b/verify-otp
```

JWT claim 逐字保留大写：`{"userID":"<大写变体>","role":"INTEGRATED_DP_OPERATOR","dpId":"...","cpId":""}`。

同 token 读取 b2c 资产：

```http
GET /v1/users/b2c/me
→ 404 | 106B {"error":"user not found","errCode":"RECORD_NOT_FOUND"}

GET /v1/users/b2c/vouchers/my?limit=100
→ 200 | 85B {"vouchers":[],"totalVouchers":0,"paginationInfo":{"nextCursor":"","hasMore":false}}
```

对照：同 UUID **小写**真实主体的既有 token 历史值为 `me 200 | 1047B`、`vouchers 200 | 25731B / 51 条` ⇒ 大写行是独立空主体，不是同一身份的另一种写法。

## 判据

| 观察 | 结论 |
|---|---|
| 首次 PUT 200 → DELETE 200 → 同 ID 再 PUT 恒 500（≥3 次） | 不可逆墓碑成立 |
| 同批新 UUID PUT 200 | 排除接口故障 / 全局写保护 |
| 大小写两种拼法均 PUT 200 | 主键大小写敏感，可并存两行 |
| 大写 token 的 b2c me 404 / vouchers 空包，小写真实主体有数据 | 影子主体互不相通 |
| 状态冲突以 500 而非 409 呈现 | 错误码误导，调用方无法区分「不可重建」与「服务故障」 |

## 常见失败原因

1. `401 | 103`：`storeId` 缺失或错误；或 `Source` 头未带。
2. 任何 userID 都 500：接口整体故障 / Bearer 权限不足 —— 先做步骤 0 与步骤 3 的阳性对照。
3. 500 内层出现 403 FORBIDDEN：部分字段组合（省略 role/dp）会先把内部 403 包成 500，补全字段再看。
4. 大写变体建行成功但登录不了：检查是否收到开户信临时口令；OTP 需从自持邮箱实时取。
5. 想用 POST/PATCH 重建：分别 `405` / `404`，重建入口只有 `PUT`。
6. 用真实用户邮箱做测试：禁止；一律使用自持一次性邮箱。

## 影响与边界

- 需要一枚高权 Bearer，本身不是权限边界突破，而是高权运维面的**数据完整性 / 可用性**缺陷。
- 永久阻断依赖「删除后可用同 ID 重建」的运维流程：改绑邮箱失败回滚、误删恢复、租户迁移、幂等重放。
- 同形影子主体导致审计 / 对账只按 userID 字符串呈现时无法区分两行，可用于伪造「与真实用户同 ID」的操作留痕（本例未直接读到他人数据）。
- 未验证生产环境是否同构，仅在 stage 实测。
- 证伪条件：① 若对从未 DELETE 过的既有 userID 仅改 email 的 PUT 也 500 → 「墓碑由 DELETE 造成」归因需改（影响不变）；② 若等待 ≥24h 后同一 userID 可重建 → 应收窄为「有 TTL 的软删除」；③ 若大写变体 token 能读到小写真实主体的 b2c me / 券包 → 「影子主体互不相通」推翻，需升级为身份混同。