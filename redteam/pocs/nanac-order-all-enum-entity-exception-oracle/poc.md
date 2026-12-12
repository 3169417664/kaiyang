# nanac /order/all：Spring/JPA 异常原样回显 → 枚举常量 + 实体属性 oracle

> 定性边界：泄漏的是内部包名、枚举类名、JPA 实体名与接口参数结构，属实现细节暴露；本次未造成数据访问控制绕过，不宣称越权。与 kb#944（同站 `/lianlianpay/withdrawal` 泄漏控制器/DTO 字段）是同一「全局异常未脱敏」根因的不同出口，本条记录列表接口的枚举/属性 oracle。

## 1. 一句话

任意已登录普通用户（admin=false）向 `POST /order/all` 传入非法枚举值或非法排序字段，服务端把未包装的 Spring/JPA 异常文本直接返回：

- 非法枚举值：`No enum constant com.izouma.nineth.enums.OrderStatus.<X>`
- 非法排序字段：`No property '<X>' found for type 'Order'!`

合法值返回 200、非法值返回 500，构成真假分叉，可离线枚举出合法枚举常量与实体属性。`/mintOrder/all`、`/domainOrder/all` 同病（分别回显 `MintOrderStatus` / `MintOrder`、`DomainOrder`）。

## 2. 前置条件

1. 任意普通用户有效 `accessToken`（`admin=false`、`authStatus=NOT_AUTH` 即可，无需管理员）。
2. 请求带 `Content-Type: application/json`，body 为前端 Jackson `PageQuery` 结构：`{"page":0,"size":5,"query":{...},"sort":"field,desc"}`。
3. 接口在全局鉴权内：匿名请求返回统一 401 页（本目标约 845B），必须先有登录态。

## 3. 复现步骤

### 3.0 基线：确认普通用户

```http
GET /user/my HTTP/1.1
Host: <TARGET>
Authorization: Bearer <REDACTED>
```

判据：`200`，JSON 含 `"id"`、`"admin":false`。

阴性对照（可选）：无 Authorization 打 `/order/all` → 401 统一页，无内部信息。

### 3.1 阳性对照：合法枚举值

```http
POST /order/all HTTP/1.1
Host: <TARGET>
Authorization: Bearer <REDACTED>
Content-Type: application/json

{"page":0,"size":5,"query":{"status":"FINISH"}}
```

判据：

```http
HTTP 200
{"content":[],"totalElements":"0",...}
```

`{"status":"PROCESSING"}` 同样返回 200。说明 `FINISH` / `PROCESSING` 是 `OrderStatus` 的合法常量。

### 3.2 非法枚举值 → 回显枚举全限定名

```http
POST /order/all HTTP/1.1
Host: <TARGET>
Authorization: Bearer <REDACTED>
Content-Type: application/json

{"page":0,"size":5,"query":{"status":"WITHDRAW"}}
```

判据：

```http
HTTP 500
{"code":-1,"error":"The system is busy, please try again later.",
 "message":"No enum constant com.izouma.nineth.enums.OrderStatus.WITHDRAW; nested exception is java.lang.IllegalArgumentException: No enum constant com.izouma.nineth.enums.OrderStatus.WITHDRAW"}
```

得到：枚举全限定名 `com.izouma.nineth.enums.OrderStatus`、内部包命名空间、以及「该值不合法」的明确信号。

### 3.3 非法排序字段 → 回显 JPA 实体名

```http
POST /order/all HTTP/1.1
Host: <TARGET>
Authorization: Bearer <REDACTED>
Content-Type: application/json

{"page":0,"size":5,"sort":"zzz,desc"}
```

判据：

```http
HTTP 500
{"code":-1,"error":"The system is busy, please try again later.",
 "message":"No property 'zzz' found for type 'Order'!"}
```

得到 JPA 实体名 `Order`。把候选属性名逐个替换 `zzz`：返回 200 即属性存在，返回 500 即不存在 —— 属性存在性 oracle。

### 3.4 同族接口平移

```http
POST /mintOrder/all
{"page":0,"size":5,"query":{"status":"WITHDRAW"}}
→ 500 "...No enum constant com.izouma.nineth.enums.MintOrderStatus.WITHDRAW"

POST /mintOrder/all
{"page":0,"size":5,"sort":"zzz,desc"}
→ 500 "...No property 'zzz' found for type 'MintOrder'!"

POST /domainOrder/all
{"page":0,"size":5,"sort":"zzz,desc"}
→ 500 "...No property 'zzz' found for type 'DomainOrder'!"
```

## 4. 判定逻辑

| 观察 | 结论 |
|---|---|
| 合法枚举值 200、非法枚举值 500 且回显 `No enum constant <全限定名>` | 异常来自服务端枚举解析，非 WAF/网关；内部枚举类名暴露 |
| 非法排序字段 500 且回显 `No property 'x' found for type '<实体>'` | JPA 实体名暴露，且可作属性存在性 oracle |
| 同 payload 在 /mintOrder/all、/domainOrder/all 复现且实体名不同 | 根因是全局异常处理，不是单接口偶发 |
| 匿名同接口 → 401 统一页 | 泄漏依赖登录态，非公开非预期 |

## 5. 可枚举出的信息（示例，按实测）

- 枚举类：`com.izouma.nineth.enums.OrderStatus`、`com.izouma.nineth.enums.MintOrderStatus`
- 合法常量（已实测）：`FINISH`、`PROCESSING`（`WITHDRAW` 非法）
- JPA 实体：`Order`、`MintOrder`、`DomainOrder`
- 接口参数结构：`page` / `size` / `query.status` / `sort`（`field,desc`）

> 枚举常量表与属性名可用字典逐条探测，每次只改一个字段；遇 200 记存在、500 记不存在。不要把一次 500 当成接口不可用。

## 6. 失败常见原因

1. **拿不到异常文本**：目标可能已统一异常文案 / 关闭 `server.error.include-message`；此时只有 500，无细节，不代表接口不存在。
2. **用匿名请求测**：全局过滤器直接 401，看不到 Spring 异常；必须有普通用户 token。
3. **没带 `Content-Type: application/json`**：可能走不到 Jackson 绑定，触发不了枚举/属性异常。
4. **字段名猜错方向**：以回显的全限定名/实体名为准，不要照前端 bundle 猜后端字段。
5. **频率/风控**：连续 500 可能触发 WAF，请求间隔 ≥3s，不重试超时端点。
6. **把低危写成越权**：本漏洞只泄漏实现结构，不提供他人数据读取；越权结论需另找接口验证。

## 7. 影响与定级

- 泄漏内部包名、枚举类名、JPA 实体名、列表接口参数结构与合法取值。
- 可作为枚举常量与实体属性存在性 oracle，显著降低后续打订单/提现链路的字段猜测成本。
- 未造成数据访问控制绕过、未造成资金影响，定 **low**。

## 8. 修复视角

- 全局异常处理统一返回泛化文案，禁止把 `exception.getMessage()` 拼进响应。
- 枚举绑定失败映射为统一 400 参数错误；JPA 排序字段改为服务端白名单映射，禁止客户端传任意属性名。
- 生产环境关闭 `server.error.include-message` / stacktrace。

## 9. 出处

- task#222 / finding#431（verdict=verified、status=confirmed）
- 原始回显：`/opt/artex/data/tasks/222/i17433/r_enum_*.bin`、`r_sort_*.bin`
- 关联：kb#944（同站 `/lianlianpay/withdrawal` 控制器/DTO 字段泄漏，同一异常未脱敏根因）