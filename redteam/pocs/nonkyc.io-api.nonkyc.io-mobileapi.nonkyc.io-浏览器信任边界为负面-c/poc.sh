# nonkyc.io 浏览器信任边界（CORS / Cookie / Host 头）负面情报

## 结论（2026-11-19，task#30 intent#13193）
- **CORS**：主站 nonkyc.io（Sails）未实现 CORS，带任何 Origin 的 200 响应均无 Access-Control-*；
  api.nonkyc.io / ws.nonkyc.io / mobileapi.nonkyc.io（Fastify）为 deny-by-default：**带任意 Origin 即 403**
  `{"code":403,"message":"Client error"}`，无 ACAO/ACAC；不带 Origin 才 200 并带 `Vary: Origin`。
  实测被拒 Origin：`https://evil.example`、`null`、`https://evilnonkyc.io`、`https://x.nonkyc.io.evil.example`、
  `https://mm.nonkyc.io`、`https://nonkyc.io`、`https://www.nonkyc.io`、`https://api.nonkyc.io`、`http://nonkyc.io`、
  `https://trade.nonkyc.io`、`capacitor://localhost`、`http://localhost`。
- **Cookie**：`sails.sid` = `Path=/; Expires=…; HttpOnly; Secure; SameSite=Lax`，**无 Domain（host-only）**；
  `__cflb`（CF LB）= `HttpOnly; SameSite=None; Secure; Path=/`，非会话载体；全量捕获中 `Domain=` 出现 0 次。
  api/ws/mobileapi 不设会话 Cookie（X-API-KEY + Bearer 头认证；空体 POST `/api/v2/mobile%2Flogin` → 401 Not Authorized，无 Set-Cookie）。
- **Host / X-Forwarded-Host / Forwarded**：`Host: evil.example` → CF 边缘 403；XFH/Forwarded 注入后页面 canonical 与
  og:url 仍为 `https://nonkyc.io/...`，59 个响应 body 中 `evil` 出现 0 次；`/js` 301 使用相对 Location `/js/`；
  `/admin` 401（鉴权在重定向之前）。**无重置链接/开放重定向可回显外部域**。
- **错误页反射**：主站 404 `Not Found`(9B) 与 400 `{"error":"Invalid asset id"}`、api 404 0B / 403 固定 JSON，
  均不回显 Origin 或 Host。

## 旁注
- 本轮 `/password/forgot` 与 `/signup`（无尾斜杠）返回 CF 托管挑战（`cf-mitigated: challenge`），与历史「恢复页不在挑战覆盖内」的记录不一致，可能是策略变更/自适应挑战。
- 主站 `/api/v2/time` → 404（Fastify 侧 200/28B），Sails 与 Fastify 路由集不同。
- api 根与 mobileapi 根匿名可打开 Swagger UI，XFH 不影响其资源引用。

## 证伪条件
出现任意以下现象即推翻：ACAO 逐字反射任意 Origin（含 null）且 ACAC:true；会话 Cookie 带 `Domain=.nonkyc.io` 或缺失 HttpOnly/Secure/SameSite；
canonical / Location / 重置链接中出现攻击者域；错误页回显 Origin/Host。