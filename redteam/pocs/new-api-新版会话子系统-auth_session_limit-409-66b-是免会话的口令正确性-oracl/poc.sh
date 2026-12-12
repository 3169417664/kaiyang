# New API 新版会话子系统：AUTH_SESSION_LIMIT(409/66B) 作为免会话的口令正确性 oracle

## 原理
新版 New API（本实例 version=main-7bb0804ad）把 `/api/user/login` 拆成两段：
1. `ValidateAndFill`：校验用户名/口令。失败 → `200 + 163B` 通用文案
   `{"message":"Username or password is incorrect, or user has been banned","message_key":"...","success":false}`
2. 会话签发：给该账号建/复用会话。该账号活跃会话或签发配额已满 → `409 + 66B`
   `{"code":"AUTH_SESSION_LIMIT","message":"Conflict","success":false}`
   （源码 `service/auth_session.go` `writeAuthSessionError` 把 `ErrUserSessionLimit` 映射为 `StatusConflict`）

因此 **409 必然位于口令校验之后**：能打出 409 就说明口令是对的。整个判定不需要会话、不产生成功登录日志、不下发 token、不占会话位。

## 前置条件
- 目标为 New API / one-api 系新版（先 `GET /api/status` 看 `version`；老代际/one-api 无此分支）。
- `curl --noproxy '*'` 直连：配额按账号计，但走代理会改写源 IP 使"是否 IP 限流"的对照失效。
- 候选口令对，必须是合规范围内的弱凭据验证（本批仅一对，不扩字典）。

## 三步定性

### 1) 基线：接口存在且需 token
```bash
curl -sS --noproxy '*' -H 'Accept: application/json' https://<host>/api/user/self
# → 401 / 142B {"code":"AUTH_UNAUTHORIZED","message":"Unauthorized, invalid access token",...}
```

### 2) 对照：错误口令走不到签发阶段
```bash
curl -sS --noproxy '*' -D - -H 'Content-Type: application/json' \
  -X POST https://<host>/api/user/login -d '{"username":"root","password":"admin"}'
# → HTTP 200 / 163B  通用文案
```
至少 2~3 组不同错口令，确认全部 200/163B（排除"任意请求都 409"的假阳性）。

### 3) 候选口令：409 即命中
```bash
curl -sS --noproxy '*' -D h.txt -H 'Content-Type: application/json' \
  -X POST https://<host>/api/user/login -d '{"username":"root","password":"<candidate>"}'
# → HTTP/2 409 / 66B {"code":"AUTH_SESSION_LIMIT","message":"Conflict","success":false}
#   响应头：content-type: application/json; charset=utf-8
#           cache-control: no-store, no-cache, must-revalidate, private, max-age=0
#           via: 1.1 Caddy
#           x-new-api-version: <version>
#   必须没有：Set-Cookie / Retry-After / X-RateLimit-*
```

### 4) 确认不是短 TTL（间隔 ≥95s 复测 2 次）
190 秒观察窗内逐字节相同 → 该配额不是分钟级自然过期型。同时看 `/api/status` 的 `start_time`：实例已运行数小时未重启，排除"重启重置"。

## 判读矩阵
| 响应 | 含义 |
|---|---|
| 409 / 66B / `AUTH_SESSION_LIMIT` / 无 Set-Cookie | **口令正确**，会话签发被账号级配额挡下 |
| 200 / 163B 通用文案 | 口令错误 |
| 200 + `Set-Cookie` | 登录成功（配额已释放/服务重启），直接进后台 |
| 429 / 带 Retry-After 或 X-RateLimit-* | 属通用限流，本条不成立 |
| 任意用户名都 409 | 属全局限流或账号存在性分支，本条不成立 |

## 阴性边界（同批顺带证否的路线，别重复投入）
JWT 通道同批 11 发全阴，另 2 发带自签 token 打 `/api/option/` 亦 401/142B：
- 真实 token（签名有效、exp 已过）→ `401 / 187B` `AUTH_TOKEN_EXPIRED`（服务端先验签再查 exp）
- 同 token 翻转签名末字符 / 保留签名篡改 payload（role=100、username=root）→ `401 / 142B` `AUTH_UNAUTHORIZED`
- 按上述「142B vs 187B」1-bit 判据测 10 组 HS256 弱密钥（nerver/chong/nerver123/chong123/12345678/123456/secret/admin/oneapi/new-api），token 结构对齐真实 access token（`token_use=access`、`sid=uuid`、`uv=1`、`sv=1`、`iss=new-api`、`sub="1"`、`aud=["new-api-dashboard"]`、exp/nbf/iat/jti，payload 叠 `{id:1,user_id:1,username:"root",role:100}`）→ **10/10 全部 401 / 142B**，无一条 187B 或 200。
⇒ 签名密钥不弱，JWT 伪造通道不可用，实现严格。

## 影响与定级
- 该 oracle 只泄 1 bit（候选口令是否正确），但有三项规避属性：不下发 token、不写成功登录日志、不占会话位；检测侧只看到 409 而非成功登录。
- 定 **low**：需要先持有候选口令；409 本身不提供访问控制验证能力。
- 本次未取得会话、未读 `/api/user/self` 的 role、未取 `/api/option/`（SQL_DSN）、未取 `/api/redemption/`、未取 `/api/channel/`。

## 证伪条件
1. 确定错误的口令也能打出 409 → 本条不成立（本批 3 组错口令全 200/163B）。
2. 409 可由账号存在性单独触发（不验口令）→ 形态不同（同 username 错口令仍 200 通用文案）。
3. 409 响应头出现 Retry-After / RateLimit-*，或对同 IP 任意用户名普遍出现 → 属通用限流（实测 4 组中仅 root/12345678 命中 409）。

## 回捡触发条件
账号会话释放 / 服务重启（判据：`GET /api/status` 的 `start_time` 变化）/ 运维改密。届时同一对凭据若返回 200 即拿下会话：先 `GET /api/user/self` 读 `role`，`role≥10` 为真超管，可直通 `/api/option/` 与 `/api/redemption/`。

## 配额纪律
单入口 ≤50 发、≤5 分钟（本批 20 发即护栏上限）。本判据 3~5 发即可定性，不要当字典跑量工具。