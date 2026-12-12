# SIWE 会话登出未在服务端撤销：cookie 在剩余 TTL 内持续有效

## 一句话

`POST /api/v2/auth/logout`（等价 `/api/v2.1/auth/logout`）只返回 `{"ok":true}` 并通过 `Set-Cookie` 让浏览器删除 `alpix_session`；服务端既不吊销会话、也无 refresh/轮换机制。登出后拿同一 cookie 再打 `GET /api/v2/auth/whoami`，仍返回完整身份与菜单权限，直到 12h TTL 到期。对无 cookie / 垃圾 cookie 的登出同样返回 200。

影响：若会话 cookie 被获取（日志、备份、终端、XSS），受害者主动登出也无法使其失效，攻击者可在剩余最长 12 小时内持续冒用身份。

## 前置条件

- 一个可自行签名的以太坊 EOA（用于走正常 SIWE 登录，取得对照会话）。
- 目标站 SIWE 链路可用：`/api/v2.1/auth/nonce` → `/api/v2.1/auth/verify`。
- 验证目标：登出后服务端会话是否失效（决定 cookie 泄露场景下的残余暴露窗口）。

## 复现步骤

### 1) 取服务端签发的 SIWE message/nonce

```http
POST /api/v2.1/auth/nonce HTTP/2
Host: <TARGET>
Content-Type: application/json

{"address":"0x<EOA>","chain_id":1}
```

判据：`200`，返回 `nonce`（32 hex）、`message`（EIP-4361 原文，含 domain/address/URI/Version/Chain ID/Nonce/Issued At/Expiration Time）、`expires_at`（约 +5min）。

### 2) 签名并登录，取得对照 cookie

用 `eth_account` 对 `message` 原文做 `sign_message`，然后：

```http
POST /api/v2.1/auth/verify HTTP/2
Host: <TARGET>
Content-Type: application/json

{"address":"0x<EOA>","message":"<第 1 步 message 原文>","signature":"<0x...>"}
```

判据：`200 {"ok":true,"tenant_id":"...","wallet_address":"0x...","expires_at":"..."}`，并下发

```http
Set-Cookie: alpix_session=<payload>.<hmac>; Path=/; HttpOnly; Secure; SameSite=Lax
```

`payload` 为明文（base64/JSON），可解出 `sub`、`tenant_id`、`exp`；`exp - iat = 12h`。

### 3) 登出前基线

```http
GET /api/v2/auth/whoami HTTP/2
Host: <TARGET>
Cookie: alpix_session=<C1>
```

判据：`200 {"sub":"0x...","tenant_id":"...","wallet_address":"0x...","expires_at":"...","is_admin":false,"roles":[],...}`。

### 4) 登出

```http
POST /api/v2/auth/logout HTTP/2
Host: <TARGET>
Cookie: alpix_session=<C1>
```

判据：

```http
HTTP/2 200
set-cookie: alpix_session=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT; HttpOnly; Secure; SameSite=Lax
{"ok":true}
```

响应中**没有任何服务端会话吊销/版本号变更**，只有让浏览器删 cookie 的指令。

### 5) 用同一 cookie 再访问（核心判据）

```http
GET /api/v2/auth/whoami HTTP/2
Host: <TARGET>
Cookie: alpix_session=<C1 原值>
```

判据：仍为 `200`，且 `sub` / `tenant_id` / `expires_at` 与登出前完全一致 ⇒ 会话未在服务端撤销。

换 `/api/v2.1/auth/logout` + 第二个钱包的 control channel 复验，结果相同。

## 判定逻辑

| 观察 | 结论 |
|---|---|
| 登出响应只有 `Set-Cookie: ...; Expires=1970` | 仅客户端清除 |
| 登出后同一 cookie 仍 200 且身份/exp 不变 | 服务端未吊销，漏洞成立 |
| 登出后同一 cookie 变 401/403 | 已有服务端吊销，非本问题 |
| 无 cookie / 垃圾 cookie 登出也 200 | 登出接口本身不校验会话，佐证无状态 |

## 失败常见原因

1. **cookie 已过期**：12h TTL 内验证；跨天再测会得到 401，误判为"已吊销"。
2. **用了新会话**：登出后浏览器自动删 cookie，若脚本重新登录拿到新 cookie 再测，看不出问题；必须保存**登出前**的原值。
3. **HMAC 校验失败**：手工改 payload 会导致 401，需用服务端原样下发的 cookie。
4. **CDN/边缘缓存 whoami**：确认响应不是缓存（看 `cf-cache-status`/`x-cache`，或加随机 query）。
5. **cookie 有 IP/UA 绑定**：换出口 IP 或 UA 可能 401，需与签发时一致。
6. **只测了前端跳转**：SPA 登出后跳登录页不代表服务端失效，必须直接打 API 验证。

## 影响与定级

被动影响型：本身不提供入口，但显著延长 cookie 泄露后的可利用窗口（最长 12h），且受害者"登出"这一动作失效。定 low；若 cookie 可经 XSS/日志获取，组合后风险上升。

## 修复视角

- 服务端维护会话状态（jti/版本号/黑名单），登出即吊销；或在用户表存 `session_epoch` 并在校验时比对。
- 缩短 TTL、引入 refresh token 轮换，登出同时吊销 refresh。
- 登出接口对无效/缺失 cookie 返回明确状态，不要一律 200。