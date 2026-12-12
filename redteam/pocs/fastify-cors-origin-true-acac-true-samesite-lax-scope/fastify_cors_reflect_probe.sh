# Fastify CORS origin:true + credentials:true —— 任意 Origin 反射与影响面定级

## 一、结论与原理

`@fastify/cors` 以 `{ origin: true, credentials: true }` 全局注册时，服务端把请求里的
`Origin` 原样回写到 `Access-Control-Allow-Origin`，并同时下发
`Access-Control-Allow-Credentials: true`。这等于放弃了 Origin 白名单：
任何站点（包括 `null`、`https://<target>.evil.example`、`https://evil-<target>`）
的跨源 `fetch(..., {credentials:'include'})` 都能通过预检并读取响应体。

真正的危害取决于两件事，必须分开判定：

1. **CORS 侧**（服务端配置，任何人可取证）：ACAO 回显 + ACAC:true。
2. **Cookie 侧**（浏览器策略）：会话 cookie 的 `SameSite` / `Domain` / `HttpOnly`。
   - `SameSite=Lax` + host-only → 纯第三方域页面**不会**携带 Cookie，只能由
     `*.eTLD+1` 同站子域发起（含悬空子域接管、同站 XSS / HTML 注入）；
   - `SameSite=None` 或无该属性（旧客户端）→ 任意第三方域即可，等级显著上升。

## 二、实测记录（目标形态：Fastify + SIWE 会话）

入口：`/api/v2/auth/whoami`、`/api/v2.1/tenants/me`、`/api/v2.1/admin/traders`

### 1) 预检放行任意 Origin + 允许凭据头

```http
OPTIONS /api/v2/auth/whoami HTTP/1.1
Host: <target>
Origin: https://evil.example
Access-Control-Request-Method: GET
Access-Control-Request-Headers: authorization,content-type
```
```http
HTTP/2 204
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
access-control-allow-methods: GET,HEAD,PUT,PATCH,POST,DELETE
access-control-allow-headers: authorization,content-type
```

### 2) 携带会话读取身份数据（私有响应体 + 反射头）

```bash
curl -sS -D - -H 'Origin: https://evil.example' \
     -H 'Cookie: alpix_session=<低权有效会话>' \
     https://<target>/api/v2/auth/whoami
```
```http
HTTP/2 200
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
vary: Origin

{"sub":"0x....","tenant_id":"4589ec41-....","wallet_address":"0x....",
 "expires_at":"2026-11-11T03:01:11.009Z","is_admin":false,...}
```

租户元数据同理：

```bash
curl -sS -D - -H 'Origin: null' -H 'Cookie: alpix_session=<低权有效会话>' \
     https://<target>/api/v2.1/tenants/me
# 200, access-control-allow-origin: null, access-control-allow-credentials: true
# body {"tenant_id":"...","wallet_address":"0x....","plan":"free","usage_summary":{...}}
```

### 3) 全局策略与鉴权解耦（升级链打点）

```bash
curl -sS -D - -H 'Origin: https://evil.example' \
     -H 'Cookie: alpix_session=<低权会话>' \
     https://<target>/api/v2.1/admin/traders
```
```http
HTTP/2 403
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
{"type":"about:blank","title":"Forbidden","status":403,"detail":"admin_required"}
```

403 也回显同一套头 ⇒ CORS 是 Fastify 全局钩子，不是逐路由白名单。只要鉴权面被绕过
（越权、默认口令、preHandler 缺陷），后台数据立刻变成"可跨源直读"。

### 4) 影响面界定：登录响应的 Set-Cookie

```http
Set-Cookie: alpix_session=...; Path=/; Expires=<+12h>; HttpOnly; Secure; SameSite=Lax
```

无 `Domain` 属性 ⇒ host-only；`SameSite=Lax` ⇒ 跨站（cross-site）子资源/脚本请求不带 Cookie。
所以本项目判 **medium**：需要攻击者控制 `*.eTLD+1` 下的同站子域（悬空 CNAME、
子域接管、同站存储型 XSS / HTML 注入）才能闭合。

## 三、判据清单

| 检查项 | 阳性 | 说明 |
|---|---|---|
| ACAO 是否回显请求 Origin | 等于你发的那串 | 出现 `*` 则与 ACAC 互斥，不算 |
| ACAC | `true` | 缺此项不能读带凭据的响应体 |
| `vary` | 含 `Origin` | 证明是按 Origin 动态计算而非固定值 |
| 预检 allow-methods | 含写方法 | 决定是否有 CSRF 式写操作面 |
| 预检 allow-headers | 回显 `authorization` | Bearer 型前端也会被放行 |
| 私有接口响应体 | 200 + 真实身份/租户字段 | 证明"读到的是私有数据" |
| Set-Cookie SameSite/Domain | Lax+host-only → medium；None/无 → high | 定级核心 |
| 403 路由是否同头 | 是则记录为升级链 | 不要把它当独立漏洞报 |

## 四、失败/误报常见原因

- 请求走了本机 HTTP 代理或平台 mitm：加 `--noproxy '*'`（或 requests `trust_env=False`），
  否则看到的是代理页/被改写的头。
- 只测匿名接口：匿名 200 不能证明跨源可读私有数据，必须带一个自己持有的低权会话。
- 会话已过期：401 时仍有 CORS 头，但结论不成立；换新鲜会话重测。
- Cloudflare 前置：边缘可能补/改 CORS 头，最终以"带 Cookie 的 200 私有响应体 + 同响应头"为准。
- 把 `Access-Control-Allow-Origin: *` 当作本类漏洞：`*` 与 credentials 不能共存，
  浏览器不会发送 Cookie，最多读公开数据。
- 同一牌系其它 host（例如另一套 admin 公告接口）只反射 Origin 但无 ACAC 且恒 401 —— 阴性对照，
  不能混进本条。
