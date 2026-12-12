# RefillArena GET /api/users/order-details：order_id 进入正则匹配（模式枚举 oracle + 数组入参 500）

## 指纹与前提

- 目标：Next.js + NextAuth + MongoDB/Mongoose 的礼品卡电商（本例 refillarena 系）。
- 端点：`GET /api/users/order-details?order_id=<pattern>`
- 鉴权：需要普通用户会话 Cookie `__Secure-next-auth.session-token`；匿名返回 `401 / 24B {"error":"Unauthorized"}`。
- 该账号名下需至少有一笔订单（任意状态即可）。

## 核心机理

服务端把 `order_id` 直接当作正则表达式（Mongo `$regex` / JS `RegExp`）送进查询，
而不是做字符串精确比较；查询条件实际是：

```
{ order_id: <用户可控正则> } AND { client_email: <会话 email> }
```

所以通配符与截断前缀都能命中，多一个字符则不命中 —— 这就是干净的语义判据。

## 复现矩阵（同一会话、逐条实测）

| order_id 取值 | 结果 | 说明 |
|---|---|---|
| `<本人 8 位单号>` | 200 / 115B | 基线，返回 `[{"status":0,"productId":"66215f8fa7fd7a887daf3604","cards":[],"message":"Order not ready yet, please contact us"}]` |
| `.*` | 200 / 115B | 通配符被当正则执行并命中本人订单 |
| `^A` / `^0` / `\d{8}` / `^[A-F0-9]{8}$` | 200 / 115B | 各类元字符全部生效 |
| `A.CC6A71` | 200 / 115B | 点号通配 |
| `(?:A2CC)` | 200 / 115B | 分组语法 |
| `<单号前缀 7 位>`（如 A2CC6A7） | 200 / 115B | 无 `^...$` 锚定，按子串/前缀匹配 ⇒ 逐字符前缀枚举可行 |
| `<单号>X` | 404 / 27B `{"error":"Order not found"}` | 阴性对照：多一字符即不命中，排除"忽略入参直接返回固定单" |
| `0085-9088` / `%20<单号>` / `<单号>%20` / `xxx<单号>` | 404 / 27B | 非法字面量不命中 |

## 异常处理缺陷

| 入参形态 | 结果 |
|---|---|
| `order_id=[]`（URL 编码 `%5B%5D`） | **HTTP 500**，`content-length: 0`，无 JSON 错误体（未捕获异常） |
| `order_id=["<合法单号>"]` / `["AAAAAAAA"]` / `[1,2,3]` / `[{"a":1}]` | 200 / 115B（JSON 数组被弱类型归一化后当模式） |
| `order_id=[""]` / `["ZZZZZZZZ"]` | 404 |

## 归属边界（为什么只定 low）

- 三个公开已交付单 `676CA7E8` / `ABEBC407` / `A3785018` 及其 ObjectId（如 `66bb8236e2d1bf51be12a4c7`）在该端点一律 `404 / 27B`。
- 重复参数 `order_id=<本人单>&order_id=676CA7E8` 返回 200，但 `productId` 恒为本人单的 `66215f8fa7fd7a887daf3604`，从不出现他人单的 productId。
- 匿名 → `401 / 24B`。
- ⇒ 正则只在会话 email 的订单集合内生效，不存在跨账号读单与履约字段扩展。

## 影响

1. 订单号**模式枚举 oracle**：可判断长度、字符集、前缀，逐字符推进（对 8 位 hex 单号空间可大幅收窄）。
2. 正则 DoS 面：客户端可控正则进入服务端匹配，可投递灾难性回溯表达式。
3. 入参类型/异常处理缺陷：数组形态稳定 500 空体。

## 同批阴性（别再重复走）

同一个 `/api/orders` 集合读接口对 24 组选择器注入全部无效：`where` / `filter` / `query` / `conditions` / `criteria` / `$where` / `client_email` / `email` / `status` / `order_status` / `payment_status` / `q` / `search` / `keyword` / `userId` / `user_id` / `accountId` / `owner` / `limit` / `skip` / `sort` / `select`，
以及 qs 括号记法 `where[client_email]=` / `client_email[$ne]=null` / `status[$ne]=null` / `email[$in][]=`。
判定方式：响应 sha256 与无参基线（200 / 160557B / 163 单）逐字节一致。
5 个 header 选择器 `X-User-Email` / `X-Order-Id` / `X-Client-Email` / `X-Filter` / `X-Query` 响应 sha 亦与基线一致。
`POST /api/orders` 合法 body 追加 filter/where/query/order_id 对象 → 200 建单但落库文档零新增字段。

## 失败常见原因

1. 没带有效会话 → 401，容易误判为"端点不存在"。
2. 走了平台代理 → 该站 TLS 握手失败（HTTP 000），必须 `--noproxy '*'` / `trust_env=False`。
3. 用他人单号当基线 → 全 404，误判"正则不生效"；基线必须用**本人**名下真实单号。
4. 只看到 `.*` 命中就宣称 IDOR —— 必须补他人单号 404 对照，否则定级错误。