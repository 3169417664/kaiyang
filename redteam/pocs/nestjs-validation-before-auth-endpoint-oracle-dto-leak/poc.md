# 参数校验先于鉴权：免凭据泄露 DTO 契约 + 接口存在性 oracle

## 结论

NestJS 全局 `ValidationPipe` 在 Guard（鉴权）之前执行。于是无凭据请求出现三态：

| 请求 | 响应 | 含义 |
|---|---|---|
| 合法参数、无凭据 | `401 Unauthorized` | 路由存在、鉴权在后但有效 |
| 非法参数、无凭据 | `422` + class-validator 详情 / `400` ParseUUIDPipe·body-parser | 路由存在、**校验先于鉴权**、入参契约泄露 |
| 不存在路由 | `404 {"message":"Cannot GET /v1/xxx"}` | 路由不存在 |

这构成免凭据的**接口存在性 oracle**，并泄露 DTO 字段名、枚举、数值边界、路径参数类型。
本身**不产出业务数据**，属低危信息泄露；只有拿到合法凭据或另有访问控制验证时才升级为数据读取。

三种形态都实测成立：
- **A. GET query DTO**（`/v1/apply-subsidy/list`）：字段名要从 422 的 `target` 反推，猜测成本略高。
- **B. POST JSON body DTO**（`/v1/auth/refresh`）：空 body `{}` 就会报出 required 字段名，最强、最省事。
- **C. POST 创建端点 DTO**（`/v1/apply-subsidy`）：空对象回显全部必填字段、枚举与布尔类型，配合前端 zod 可还原完整契约（含 multipart 文件字段）。

## 实测 A：GET query DTO

### 1) 基线

```
GET /v1/apply-subsidy/list?take=1&order=DESC HTTP/2
Host: <TARGET>
```
```
401 {"message":"Unauthorized","statusCode":401}
```

### 2) 非法参数 → 422 回显 DTO（核心）

```
GET /v1/apply-subsidy/list?take=abc&order=zzz
```
```json
422
{
  "message": [
    {"target":{"order":"zzz","page":1,"take":null},"value":"zzz",
     "property":"order","constraints":{"isEnum":"error.fields.is_enum"}},
    {"target":{...},"property":"take",
     "constraints":{"isInt":"error.fields.is_int","min":"error.fields.min","max":"error.fields.max"}}
  ],
  "error":"Unprocessable Entity","statusCode":422
}
```
读出：字段 `order` / `page` / `take`；`order` 为枚举，`take` 有 min/max。

### 3) 边界确认

```
take=100            → 401        （合法上界）
take=101/200/500/999999 → 422 take max
page=0              → 422 page min=1
order=desc（小写）   → 422 isEnum（枚举大小写敏感，只收 ASC/DESC）
```
→ 得到精确契约：`page >= 1`、`take <= 100`、`order ∈ {ASC, DESC}`。

### 4) 路径参数类型泄露

```
GET /v1/apply-subsidy/detail/notauuid
→ 400 {"message":"Validation failed (uuid v 4 is expected)","error":"Bad Request","statusCode":400}

GET /v1/apply-subsidy/detail/11111111-1111-4111-8111-111111111111
→ 401 {"message":"Unauthorized","statusCode":401}
```
同样证明校验先于鉴权，并暴露 `id` 必须是 uuid-v4。

## 实测 B：POST JSON body DTO（/v1/auth/refresh，四主机）

同一路径在 api / apiv2 / staging-testnet-api / galaxy-reunion 四个子域均返回相同响应（etag 集合逐字节一致），证明同一构建、同一 ValidationPipe 配置。

### 0) 空 body / 空对象 → 直接报出 required 字段名

```
POST /v1/auth/refresh HTTP/2
Host: <API_HOST>
Content-Type: application/json

{}
```
```json
422
etag: W/"bf-hiHr2fZdIUsxMgoTaG4nV1BI8dg"
{"message":[{"target":{},"property":"refreshToken",
  "constraints":{"isString":"error.fields.is_string","minLength":"error.fields.min_length"}}],
 "error":"Unprocessable Entity","statusCode":422}
```
→ 不需要猜参数名，框架自己说出 `refreshToken`。

### 1) 逐约束反推（把 DTO 定义还原出来）

```
-d '{"refreshToken":""}'   → 422 {"constraints":{"minLength":"error.fields.min_length"}}
                               （minLength=1；"a" 单字符可越过校验）
-d '{"refreshToken":null}' → 422 {"constraints":{"isString":...,"notEquals":...,"minLength":...}}
                               （完整约束集：isString + notEquals + minLength=1）
-d '{"refreshToken":"a"}'  → 401/43B {"message":"Unauthorized","statusCode":401}
                               （与 /v1/auth/me 的 401 逐字节相同 → 已进入 Guard）
-d '{bad json'             → 400 {"message":"Expected property name or '}' in JSON at position 1 (line 1 column 2)",
                               "error":"Bad Request","statusCode":400}
                               （body-parser 原文外泄）
```

三态判据：**400 语法错 / 422 校验失败 / 401 鉴权失败**。422 与 401 的边界就是匿名可达的校验层 oracle。

### 2) OPTIONS 顺带泄露允许方法

```
OPTIONS /v1/auth/refresh → 204
access-control-allow-methods: GET,HEAD,PUT,PATCH,DELETE
```

### 3) 负向边界：不是 JWT 验签 oracle

对同一端点提交 100+ 种伪造 JWT（alg=none、HS256 错签、kid 注入、jku、x5u、已过期、畸形分段等），全部返回 43 字节 uniform 401，无差异化回显、无耗时差可利用。
→ 结论：该端点只暴露「校验层」，**不构成验签 oracle**；不要把 422/401 的差异误报成 token 校验缺陷。

## 实测 C：POST /v1/apply-subsidy 创建端点（空对象泄露完整创建 DTO）

同一后端（staging-subsidy-api.ark.pro）的补贴申请创建端点，无需任何凭据：

```http
POST /v1/apply-subsidy HTTP/1.1
Host: staging-subsidy-api.ark.pro
Content-Type: application/json

{}
```
→ `HTTP 422`，`message[]` 逐项回显 required 字段与约束：

```json
{"message":[
 {"target":{},"property":"communityName","constraints":{"isString":"error.fields.is_string","minLength":"error.fields.min_length"}},
 {"property":"communityGroup","constraints":{"isString":"error.fields.is_string","minLength":"error.fields.min_length"}},
 {"property":"nickname","constraints":{"isString":"error.fields.is_string","minLength":"error.fields.min_length"}},
 {"property":"tgId","constraints":{"isString":"error.fields.is_string","minLength":"error.fields.min_length"}},
 {"property":"type","constraints":{"isEnum":"error.fields.is_enum"}},
 {"property":"isOnline","constraints":{"isBoolean":"error.fields.is_boolean"}}
],"error":"Unprocessable Entity","statusCode":422}
```

配套观察：
- 非法 JSON（`{bad json`）→ 400 并回显 body-parser 原文；
- 构造满足全部 required 的合法 DTO 后，才走到 Guard 返回 401；
- 结合前端真实 zod 契约可还原 `type` 枚举为 `MAJOR / MINOR / TOTAL`，以及可选字段 `areaSize` / `country` / `groupUrl` 与三个 multipart 文件字段；
- 全流程无 Cookie / Token，未读到任何业务数据 → 仅信息泄露 / 接口存在性 oracle。

## 存在性 oracle 对照（A/B/C 通用）

```
GET /v1/nonexistent-xyz123
→ 404 {"message":"Cannot GET /v1/nonexistent-xyz123","error":"Not Found","statusCode":404}
```
判据：**404 不存在 / 401 存在且需认证 / 422|400 存在且校验前置**。
批量扫 `/v1/**` 时，凡返回 422/400 的路径都是真实部署的路由，即使 401 也不影响判定。
对 POST 端点：用 `-d '{}'` 打一发即可，422 命中即真实路由。

## 判据速查

- 422 且 body 含 `property`+`constraints` → 校验先于鉴权，DTO 泄露成立；
- 空 body/`{}` 就回 422 并要求某字段 → required 字段名白给；
- 400 `Validation failed (uuid v 4 is expected)` → ParseUUIDPipe 前置，路径参数类型泄露；
- 400 `Expected property name or '}' in JSON at position ...` → body-parser 前置，JSON 解析原文外泄；
- 合法参数仍 401，且与其它受保护端点的 401 逐字节相同 → 鉴权有效，不构成数据读取；
- 404 `Cannot GET` → 路由不存在（NestJS 默认 404 文案可作为框架指纹）。

## 价值与后续

- 资产面：用 422/400 与 404 的差异免凭据枚举真实存在的 `/v1` 路由（多子域可同批打，比 etag 判同源）；
- 暴露面：拿到精确入参契约后，一旦获得任意合法 JWT，可直接构造合法请求，减少盲猜与 WAF 触发；
- 枚举/文件字段面：创建类端点空 body 即可拿到必填字段与枚举名，配合前端 zod/schema 还原可选字段和 multipart 字段名，为后续上传/越权测试铺路；
- 与「白名单校验前置于 captcha/签名」类问题同源：**都是把校验/业务判断放在了鉴权之前**，遇到 NestJS 目标可先做这一轮三态探测。

## 修复建议

1. 全局 Guard 先于 ValidationPipe（或对未认证请求统一返回 401，不进入校验）；
2. 生产环境把 class-validator 详情与 body-parser 原文收敛为通用文案；
3. 404 与 401 的响应体/时延保持一致，避免存在性差异。