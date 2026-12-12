# 联盟后台注销不吊销 JWT：affiliate_session_v4 在注销后仍可读全部私有数据

## 一句话

`POST /affiliate/logout` 只做两件事：`Set-Cookie` 把 `affiliate_session_v4` 置空（Expires 1970）+ 重置 Plug 会话 `_affiliates_flask_key_affiliate`。服务端没有把这个 `jti` 标成已注销。用**注销前保存的同一个 JWT** 直连任意 `/affiliate/*` 私有页面，仍然 200 并渲染该联盟账号的完整数据。

与"完全不校验会话"不同，本目标的服务端是按 `jti` 查会话状态的：同账号其它旧 `jti` 会 500/302。问题精确落在"注销这一条路径没有写入吊销状态"。

## 指纹/认栈

- 登录态 cookie：`affiliate_session_v4`，JWT（ES256）。payload 可见 `sub`（联盟用户名）、`jti`（UUID）、`iat/exp`；实测 `exp=2399060515` ≈ 2046-01-08，有效期约 20 年。
- 辅助会话 cookie：`_affiliates_flask_key_affiliate`（Plug 签名会话，`SFMyNTY...`），注销时被重置为空会话。
- 页面框架：Phoenix LiveView（页面带 `phx-` 属性 / `data-phx-main`）。
- 注销接口要求 `X-CSRF-Token`，值取自已登录页面的 `<meta name="csrf-token">`；没有它会被拒。

## 前置条件

1. 一个已审批的联盟账号，能正常登录 `https://<AFFILIATE_HOST>/affiliate/login`。
2. 能取得并**保存**登录后的 `affiliate_session_v4` 原值（浏览器 devtools / Cookie 管理 / 登录接口响应）。
3. 能取到 Plug 会话 cookie 与页面 meta 里的 `csrf-token`（用于触发注销；严格说只要证明注销动作被服务端受理为 201 即可，但真实会话+CSRF 更干净）。
4. 直连目标：`curl --noproxy '*'`，python `requests(trust_env=False)`。走本地/平台代理会 TLS EOF 或拿到 CF 挑战页，属于假阴性。

## 复现步骤

### 1) 注销前基线

```http
GET /affiliate/statement HTTP/2
Host: <AFFILIATE_HOST>
Cookie: affiliate_session_v4=<JWT_ORIG>
```

判据：`200`，正文含自己的联盟用户名，JS 里可见 `affiliate_id: '<自己的ID>'`；同时下发/带出 `_affiliates_flask_key_affiliate` 与 `meta csrf-token`。

### 2) 注销（真实会话 + CSRF）

```http
POST /affiliate/logout HTTP/2
Host: <AFFILIATE_HOST>
Content-Type: application/json
X-CSRF-Token: <meta csrf-token>
Cookie: affiliate_session_v4=<JWT_ORIG>; _affiliates_flask_key_affiliate=<PLUG_SESSION>

{"return_url":"/affiliate/login"}
```

判据：

```http
HTTP/2 201
{"ok":true}
set-cookie: affiliate_session_v4=; path=/affiliate; expires=Thu, 01 Jan 1970 00:00:00 GMT; max-age=0
set-cookie: _affiliates_flask_key_affiliate=SFMyNTY....; path=/affiliate   # 空 Plug 会话
```

响应里**没有任何会话版本号变更、没有吊销确认**，只有让浏览器丢弃 cookie 的指令。

### 3) 核心复验：用注销前的同一 JWT 重放（不要重新登录）

```http
GET /affiliate/dashboard/postbacks HTTP/2
Host: <AFFILIATE_HOST>
Cookie: affiliate_session_v4=<JWT_ORIG>
```

判据：`200`，正文含自己的用户名与 postback 配置（`Postback for deposit` / `Postback for FTD` / `Postback for registration`）。

再逐个复核（实测四个面全部 200 且含自己的私有数据）：

| 路径 | 实测 |
|---|---|
| `/affiliate/statement` | 200，49772B，含用户名 + `affiliate_id: '27791'` |
| `/affiliate/dashboard/postbacks` | 200，54433B，含用户名 + 三条 postback |
| `/affiliate/dashboard/profile` | 200，108088B，含用户名 |
| `/affiliate/dashboard/deals` | 200，68445B，含用户名 |

### 4) 对照实验（把「注销没吊销」和「根本不校验会话」分开）

- 同账号、另一个旧 `jti` 的 token → `GET /affiliate/statement` 返回 `500 2330B "General error"`，或 `302 Location: /affiliate/login?return_path=/affiliate/statement`。
- 同账号、当前有效 `jti` 的 token → `200 49686B`。
- 把 JWT payload 改 1 个字符 → `302 /affiliate/login`（签名校验不通过）。

结论：服务端有按 `jti` 的会话状态表，验签也正常；唯独注销动作没有把该 `jti` 标记失效 ⇒ 定级为会话吊销缺失，而不是签名/鉴权完全缺失。

## 判定逻辑

| 观察 | 结论 |
|---|---|
| 注销响应仅 1970 过期 Set-Cookie，无其它状态变更 | 只是客户端清除 |
| 注销后同一 JWT 仍 200 且渲染私有数据 | 服务端未吊销，漏洞成立 |
| 注销后同一 JWT 变 302/500 | 已有服务端吊销，非本问题 |
| 同账号不同 jti 表现不一致（旧 500/302、新的 200） | 证明 jti 会话表存在，排除"只验签" |
| JWT 篡改后 302 | 排除"验签关闭" |

## 影响

- 令牌有效期约 20 年（实测 exp≈2046）。任何一次泄露（日志、代理、备份、终端、XSS/前端读取、共享设备）都无法通过"用户自己注销"来终止，只能在服务端按 jti 拉黑。
- 对联盟后台来说，受害者数据面 = 流量报表、转化/流水、deal 条款、postback 配置（可被用于进一步改写回调/接走转化）。

## 失败常见原因

1. **没保存原 JWT**：浏览器登出后 cookie 已被清，脚本若重新登录取新 token，就看不出问题——必须复用注销前那份字符串。
2. **把 302 当"已吊销"**：本目标的 302 也可能来自签名失败或 jti 已在服务端过期，先看响应体/对照同账号新 jti。
3. **500 "General error" 被误判为环境故障**：这是本栈对"会话不存在/旧 jti"的稳定回显（2330B 左右），是有效对照而非失败。
4. **走代理**：`curl` 需 `--noproxy '*'`，否则 TLS EOF / CF 拦截 → 假阴性。
5. **只带 JWT 的首次请求被 302**：检查是否漏了 `User-Agent`、是否跨了 IP 绑定、是否 jti 真已过期；此时换刚登录的 jti 重测。
6. **注销请求缺 CSRF**：`X-CSRF-Token` 缺失会被拒，没拿到 201 `{"ok":true}` 就不能说注销动作被服务端受理过。

## 修复视角

- 服务端维护 jti 会话表/黑名单，`/affiliate/logout` 时把当前 jti 置为已吊销（或提升用户级 `session_epoch`）。
- 大幅缩短 JWT 有效期 + refresh 轮换，注销同时吊销 refresh。
- 注销响应应体现服务端状态变更（吊销结果），而不是只有 Set-Cookie。

## 相关条目（同类漏洞、不同目标/栈）

- `siwe-logout-no-server-side-session-revocation`（id 945，traders.alpix.io，SIWE HMAC cookie，12h TTL）
- 同目标其它面：`affiliate-impersonate-unauth-session-cookie-login-csrf`（id 571）、`affiliates-partners-postbacks-selected-cross-tenant-idor-rw`（id 1031）、`affiliate-postback-server-side-delivery-hijack-proof`（id 1056）