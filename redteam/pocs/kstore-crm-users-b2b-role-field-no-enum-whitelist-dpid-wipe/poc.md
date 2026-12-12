# KStore CRM /v1/users/b2b 角色字段无枚举白名单 + 角色变更静默清空 dpId

> 归类：业务逻辑 / 写入侧输入校验（权限模型完整性与数据一致性）。severity=medium。
> 结论边界：本条只证明「role 字段无白名单 + 自造角色可进 JWT + dpId 被静默丢弃」，
> 未证明任何提权或访问控制突破；复现时不要把它当提权链用。

## 1. 前置条件

| 项 | 值 |
|---|---|
| 入口 | `PUT https://<crm-host>/v1/users/b2b`（写入）、`POST https://<crm-host>/v1/users/b2b/login`（认证） |
| 身份 | 一枚 stage 侧 `SUPER_ADMIN` Bearer（JWT payload `dpId:"*"`、`cpId:"*"`） |
| 请求头 | `storeId: <store-slug>`（前端公共租户头，实测不参与鉴权）、`Content-Type: application/json` |
| 网络 | 必须直连：`curl --noproxy '*'` 或 python `http.client(verify=False)` / `requests(trust_env=False)`；本机 mitmproxy 会改写响应，是本类目标第一假阴性来源 |
| 测试数据 | 只用自建邮箱（`zz-<rand>@example.com` 之类）；改既有账号前先记录 `role` 与 `associatedDpID` 原值 |

SUPER_ADMIN token 的取法不在本条范围内（见同族弱口令 + 2FA TOFU 条目），本文只把 token 当已知前提。

## 2. 复现步骤

### 步骤 A — role 字段接受任意未定义字符串

```http
PUT /v1/users/b2b HTTP/1.1
Host: <crm-host>
Authorization: Bearer <SUPER_ADMIN_JWT>
storeId: <store-slug>
Content-Type: application/json

{"userID":"","email":"zz-<rand>@example.com","role":"ZZZ_QA_ROLE_<rand>","associatedDpID":"<associated-dp-id>"}
```

实测回显：`HTTP 200 | 314B`

```json
{"userid":"<new-uid>","email":"zz-<rand>@example.com","role":"ZZZ_QA_ROLE_<rand>","associateddpid":"<associated-dp-id>", ...}
```

同法 `role` 传 `AUDIT` / `ALL_ACCESS_DP` / `DP_SUPER_ADMIN` 均 200 落库。

### 步骤 B — 落库判据（必做，排除「只回显不落库」）

```http
GET /v1/users/b2b?limit=200 HTTP/1.1
Host: <crm-host>
Authorization: Bearer <SUPER_ADMIN_JWT>
storeId: <store-slug>
```

实测：`HTTP 200 | 25865B`，`users[]` 中该 uid 的 `role` 仍为 `ZZZ_QA_ROLE_<rand>` ⇒ 真实写入存储。

### 步骤 C — 自造角色被原样签进 JWT

把一枚**自持低权测试账号**的 role 改成 `ZZZ_QA_ROLE_<rand>`（同样 200），随后登录：

```http
POST /v1/users/b2b/login HTTP/1.1
Host: <crm-host>
Content-Type: application/json

{"email":"<test-user>@example.com","password":"<REDACTED>"}
```

实测：`HTTP 200`，JWT payload 逐字为：

```json
{"cpId":"","dpId":"","email":"<test-user>@example.com","role":"ZZZ_QA_ROLE_<rand>","userID":"<uid>"}
```

判据：服务端对该角色名未做任何存在性/枚举校验即签发。注意 `dpId` 此时已是空串（见步骤 D）。

### 步骤 D — 角色变更静默丢弃 associatedDpID（数据一致性缺陷）

```http
PUT /v1/users/b2b HTTP/1.1
Host: <crm-host>
Authorization: Bearer <SUPER_ADMIN_JWT>
storeId: <store-slug>
Content-Type: application/json

{"userID":"<uid>","email":"<test-user>@example.com","role":"DP_SUPER_ADMIN","associatedDpID":"<associated-dp-id>"}
```

- 写接口：`HTTP 200 | 314B`，响应里 `"role":"DP_SUPER_ADMIN","associateddpid":"<associated-dp-id>"`（看起来正常）
- 重新登录后 JWT：`{"cpId":"","dpId":"","role":"DP_SUPER_ADMIN","userID":"<uid>"}` —— **传入的 dp 未被保留，dpId 被清空**
- 后果：`/v1/users/b2b`、`/v1/user-roles`、`/v1/jobs`、`/v1/users/b2c/vouchers/my`、`/v1/cart/b2c` 全部从 `HTTP 401|103` 起步，主体比改之前更受限（丢失全部 DP 维度授权）
- 改回原角色 + 原 `associatedDpID` 后，JWT 的 `dpId` 恢复为原值

### 步骤 E — 界定影响上限（不要超卖）

| 动作 | 结果 |
|---|---|
| 用低权 `INTEGRATED_DP_OPERATOR` 自己的 token 打同一 PUT | `HTTP 500`，body 内含上游 `{"errCode":"FORBIDDEN","error":"Action not allowed"}` |
| 同上，改 DELETE / GET 列表 | 同形 500 内含 403 |
| 对既有账号写 `role=SUPER_ADMIN` | `HTTP 500`，body 内含上游 `422 UNPROCESSABLE_ENTITY`（写不进） |
| 任意 role 变更后重试原先 403|103 的动作 | 均未翻 200 ⇒ 未获得任何访问控制验证能力 |

写面存在**角色闸门**（服务端按调用者角色判权），因此本条不是「任意登录用户可自提权」。真正缺口在 b2c principal 的授权链，而不在 role 字段。

### 步骤 F — 回滚

1. 把测试账号写回原 `role` + 原 `associatedDpID`，`GET /v1/users/b2b` 回读逐字段一致；
2. 本轮自建的 `zz-<rand>@example.com` 全部 `DELETE /v1/users/b2b {...}`，期望 200；
3. 再 `GET ?limit=200` 复查 `residual=[]`。

## 3. 判据速查

| 现象 | 判定 |
|---|---|
| PUT 200 但 GET 列表查不到该 role | 只是回显，**不成立** |
| PUT 200 + GET 列表回读一致 | 白名单缺失成立 |
| 登录 JWT payload 里出现自造 role 原文 | 零校验签发成立 |
| 改角色后 JWT `dpId` 为空且原 200 接口转 401|103 | dpId 静默清空成立 |
| 低权 token 打同一 PUT 得到 200 而非 500+内部 403 | 角色闸门缺失（本条未观测到） |
| 任意角色变更后 403|103 动作翻 200 | 应升级定级（本条未观测到） |

## 4. 失败常见原因

1. **走了代理**：响应体被改写，200 变 500/000，直接假阴性。一律 `--noproxy '*'` 或 `trust_env=False`。
2. **漏了 `storeId` 头**：写入面按租户上下文路由，缺头会落到别的错误分支。
3. **只看 PUT 回显不 GET 回读**：把「响应原样回显请求体」误判成落库。
4. **用改角色后重新登录的新 token 去测原接口**：若该接口本来就需要更宽的 principal，401 会被误读成「角色写法不对」。应先记录改前的基线状态码。
5. **复用 SUPER_ADMIN 的 token 去测低权边界**：边界必须用低权账号自己的 token，否则永远 200。
6. **拿 prod 主机复现**：本条在 stage 成立；prod 同路径的角色/租户行为未验证，不要默认同构。

## 5. 证伪条件

- 若 `role` 传未定义值返回 `400` 而非 `200` ⇒ 白名单缺失结论推翻；
- 若改角色后 JWT 的 `dpId` 保留具体值、且原本 `401|103` 的动作翻 `200` ⇒ 本条「未获访问控制验证」的边界推翻，应升级定级。

## 6. 与同族条目关系

- 本条是**写入面**的角色字段校验缺陷；
- `kstore-crm-stage-b2b-login-missing-auth-guard` / `kstore-crm-b2b-refresh-route-missing-auth-guard` 是同一 `/v1/users/b2b/*` 子树的**鉴权守卫缺失**，互补但不同缺陷；
- `exlr8-stage-users-b2b-dpadmin-cross-tenant-user-directory` 是同一 `users/b2b` 读面的**跨租户目录读取**；
- 三者可组合成同一条用户管理面的完整画像，但不要把任一条单独当提权链。