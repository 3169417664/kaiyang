# bo-api PUT /api/v1/user/set-self-exclusion 未挂鉴权（匿名写自我排除状态）

目标实例：`bo-api.<主域>`（本条实测于 havanafortuna.com 生产，Cloudflare 前置）
发现日期：2026-11-09 UTC
来源：task#51 finding_id=600（verified / confirmed）

## 1. 原理与前提

- 该路由在后端实现里 **没有挂 Authentication guard**（同控制器其余 `/user` 写路由都挂了）。
  请求顺序为：`Cloudflare → AJV body 校验 → 业务层（Sequelize）→ Postgres`，鉴权环节被整段跳过。
- 因此只要 body 形状合法，匿名请求即可抵达 `user_limits` 表的 INSERT/UPDATE。
- 前提：
  1. 能访问 `bo-api.<主域>`；
  2. 浏览器 UA + `Origin`/`Referer` = `https://bo.<主域>/`（否则 Cloudflare 403，返回约 5.6KB 拦截页）；
  3. `curl --noproxy '*'` 直连（走代理可能落到不同 CF 边缘，行为不一致）；
  4. 需要一个目标 `userId`（用户 ID 顺序自增，可枚举；管理端报表里也有）。

## 2. 请求形状

```http
PUT /api/v1/user/set-self-exclusion HTTP/1.1
Host: bo-api.<主域>
Content-Type: application/json
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Origin: https://bo.<主域>
Referer: https://bo.<主域>/

{"userId":987654321,"exclusionType":"permanent"}
```

- `userId`：整数，必填。
- `exclusionType`：枚举，仅 `permanent` / `temporary`。
- `duration`：可选，须 match format `"date"`（实测 AJV schema 口径）。
- 无 `Authorization`、无 Cookie。

## 3. 三态判据（关键：靠"报错类型"区分）

| 请求 | 实测响应 | 结论 |
|---|---|---|
| 无 token，空 body `{}` | `400 {"error":"RequestValidationError","code":1002,"explanation":{"body":["data must have required property 'userId'","... 'exclusionType'"]}}` | AJV 校验**先于**身份判断，校验门在位 |
| 无 token，`exclusionType:"ZZZ"` | `400 ... allowed values` | 同上；枚举由 AJV 卡 |
| 无 token，合法形状 + 不存在 userId | `500 {"errors":{"statusCode":500,"error":"InternalServerError","message":"insert or update on table \"user_limits\" violates foreign key constraint \"user_limits_user_id_fkey\"","code":1004}}` | **已过守卫，写语句真实执行**；仅因 FK 回滚 |
| 无 token，`PUT /api/v1/user/reset-password {"userId":987654321}` | `403 {"error":"UnAuthorize","code":3018}` | 对照：同类路由有守卫 |

对照组合计 10 条同批路由无 token 均 403/3018：
`update-password`、`reset-password`、`verify-kyc`、`verify-email`、`status`、`internal`、
`set-withdrawal-limit`、`set-deposit-limit`、`comment-status`（实测；另 `set-self-exclusion` 即本条缺守卫者）。

结论：不是全站无鉴权，而是 **set-self-exclusion 单点漏挂 Authentication guard**。

## 4. 影响

- 匿名者持一个合法形状 body + 任意 `userId`，即可把该玩家置为**自我排除**（`permanent` / `temporary`）。
  博彩站自我排除是合规/责任博彩状态：写入后玩家通常无法登录、存款或下注 → 针对任意玩家的**账号锁定 DoS**。
- 因用户 ID 顺序可枚举，可批量锁定（`userId` 1..N 轮发即可，注意请求速率与风控）。
- 若 `duration` 语义支持清零/短值，反向也可能被用于**解除**他人已有的自我排除（本次未验证该方向）。
- 数据面：`user_limits` 表被任意写入，属完整性破坏；同时对账/风控报表会被污染。

## 5. 零副作用验证方法（务必遵守）

- 只用 **不存在** 的 `userId`（如 987654321）：写语句会产生 FK 违约并整体回滚，不落地任何行，
  但 500 报错里带着表名 + 约束名，足以证明"写已执行"。
- 不要用真实玩家 ID。若授权范围确实要求证明落库，需自建测试账号 + 同会话内恢复 + 单独取证，
  且优先用 `temporary` + 最短 `duration`。
- 若目标返回 `403 UnAuthorize(3018)`，说明该实例已修复，本条按"已修复"记录，不要硬凑结论。

## 6. 常见失败/误判

1. **CF 拦截页**（约 5.6KB HTML）：UA 不是浏览器 UA，或 Origin/Referer 不是 `https://bo.<主域>/`，
   用主域而不是 bo 子域做 Referer 也会被拦。
2. **用非法 body 做探针 → 1002**：AJV 校验先于鉴权，空 body / 错类型永远返回 400，
   会让人误判"接口有校验所以安全"。必须先构造完全合法的 body 再看是 403 还是业务层错误。
3. **把 500 当"打不动"**：这里 500 是成功信号（FK 违约 = 写到了表）。判据是错误消息里
   出现目标表名/约束名，而不是 4xx 鉴权码。
4. **走了平台代理**：可能落到不同 Cloudflare 边缘，出现时有时无的 403。

## 7. 修复建议

1. 在 `set-self-exclusion` 上挂 Authentication guard + 操作级 RBAC（该语义本应只允许用户本人
   或客服角色、且带审计地操作，而不是任意 admin 路由裸奔）。
2. 业务层对 `userId` 先做存在性校验，返回 404/业务码，不要把 Postgres 异常（含表名、约束名）
   透出到响应体。
3. 把 `/api/v1/user/*` 写路由做一次全量鉴权回归（本次同批 10 条有守卫、1 条缺失，说明是新增路由忘挂）。
4. 自我排除状态变更加审计日志 + 变更告警（单账号短时间内被反复置位应触发风控）。
