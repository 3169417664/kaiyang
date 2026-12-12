# 用户域接口未捕获异常 → Sequelize / class-validator 原文回显

实例：https://api.betterwin.com（Cloudflare 前置）
来源：task#239 / finding_id=3284（confirmed，low）

## 1. 前置
- 零账号 / 零 Cookie。
- 头：桌面 UA + `Accept` + `Origin: https://www.betterwin.com` + `Referer: https://www.betterwin.com/` + `Content-Type: application/json`。
- `curl -sk --noproxy '*'`；目标 CF 偶发 403 挑战页（本环境约 2–4 次请求一次），命中即重试。

## 2. 两条复现（都是"缺字段"，不是构造畸形）

### 2.1 缺失 email → Sequelize WHERE 参数原文
```bash
curl -sk --noproxy '*' -X POST https://api.betterwin.com/api/v1/user/forget-password-email \
  -H 'Content-Type: application/json' \
  -H 'Origin: https://www.betterwin.com' -H 'Referer: https://www.betterwin.com/' \
  -d '{}' -D -
```
响应：
```
HTTP/2 500
{"success":false,"errors":{"code":60101,"statusCode":500,"name":"INTERNAL_ERROR",
 "message":"Handler ForgotPasswordEmailService failed: WHERE parameter \"email\" has invalid \"undefined\" value",
 "severity":"CRITICAL","retryable":true}}
```

### 2.2 空 phone → class-validator 原文
```bash
curl -sk --noproxy '*' -X POST https://api.betterwin.com/api/v1/user/signup \
  -H 'Content-Type: application/json' \
  -H 'Origin: https://www.betterwin.com' -H 'Referer: https://www.betterwin.com/' \
  -d '{"email":"probe<随机>@example.com","password":"Probe!Passw0rd#<随机>","phone":"","firstName":"Probe","lastName":"Test","currency":"USD","dateOfBirth":"1990-01-01"}'
```
响应：
```
HTTP/2 500
{"success":false,"errors":{"code":60101,"statusCode":500,"name":"INTERNAL_ERROR",
 "message":"Handler SignupService failed: Validation error: Validation isNumeric on phone failed",
 "severity":"CRITICAL","retryable":true}}
```

## 3. 判据
1. HTTP 500 + `INTERNAL_ERROR` + **框架原文**：`WHERE parameter "email" has invalid "undefined" value` 只可能来自 Sequelize 的参数校验；`Validation isNumeric on phone failed` 只可能来自 class-validator。
2. 同一接口正常入参返回 200 / 业务 4xx 结构化 JSON（同任务另一 finding 的对照），所以 500 是**输入触发的未捕获异常**，不是统一拦截层伪造。
3. 两个不同接口（forgot-password-email、signup）同一形态 ⇒ 全局异常处理器缺失/透传 err.message，而非单点。

## 4. 失败排查
| 现象 | 原因 |
|---|---|
| 403 + `Attention Required! | Cloudflare` | 缺 Origin/Referer，或出口被风控；补齐头后重试 |
| 200 + 通用文案 | 该环境已修：异常被统一包装（此时不成立） |
| 400 参数校验错误 | 网关层先拦（与目标形态不同，别硬套） |
| 500 但无可读 message | 生产模式（NODE_ENV=production）已关细节 |

## 5. 影响与边界（如实）
- 成立：向未认证用户回显 ORM/校验器的内部错误文本与信封字段（`code/name/severity`），可辅助栈与实现推断、确认 Sequelize + class-validator 技术栈。
- 不成立：本轮**未**取得 SQL 注入确证（`' OR 1=1--` 等 payload 受 CF 403 与预算限制未完成二态对照），注入面只作线索交接，不要当结论。
- 定级 low：泄露内容是错误信息，不含凭据/用户数据；但它是"异常未包装"的确证，遇到 Sequelize/TypeORM 目标可作为后续注入/越权的先导信号。