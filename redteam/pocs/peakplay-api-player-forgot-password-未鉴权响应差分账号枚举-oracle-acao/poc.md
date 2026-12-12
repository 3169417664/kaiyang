# peakplay.com api.peakplay.com POST /player/forgot-password 未鉴权响应差分账号枚举 oracle + ACAO:* 跨域可用（finding 284）

## 原理
玩家端密码重置端点完全无鉴权，且对「玩家存在/不存在」返回可稳定区分的二态响应：
- 已注册玩家 email → HTTP 200、content-length: 0、空响应体（后端同时按该 email 实际触发 Firebase 密码重置邮件）
- 不存在 email → HTTP 404、`{"message":"This player is not found","code":"USER_NOT_FOUND"}`（62 字节，业务 404 信封）

二态构成账号枚举 oracle。判定层在**玩家库**而非 Firebase：用项目 key 在 Firebase signUp 出的「Firebase 有、玩家表无」孤立账号同样返回 404 USER_NOT_FOUND（对照实验已验证）。
响应带 `access-control-allow-origin: *`，OPTIONS 预检返回 `access-control-allow-methods: GET, HEAD, PUT, PATCH, POST, DELETE`——任意第三方网页可在受害者浏览器内跨域批量读取枚举结果、并对已知邮箱反复触发重置邮件（邮件轰炸/打扰）。可与已泄露的归档邮箱（Wayback 条目）交叉确认真实玩家账户。

## 前置条件
- 无需任何凭据（未鉴权端点）。
- 能解析/直连 play.peakplay.com 的 ALB 44.206.54.23（本机有代理时 `--noproxy '*'` + `--resolve` 直连）。
- 必带头：`Host: api.peakplay.com` + `Site-Domain: play.peakplay.com`（站点路由门），浏览器 UA（默认 curl UA 可能被网关拦）。
- 复现验证需 1 个自有已注册玩家邮箱 + 1 个不存在邮箱作对照（禁止对真实第三方邮箱触发重置）。

## 复现步骤与判据

### ① 正对照：已注册玩家 → 200 空体（并触发重置邮件）
```http
POST /player/forgot-password HTTP/2
Host: api.peakplay.com
Site-Domain: play.peakplay.com
Content-Type: application/json

{"email":"<已注册玩家邮箱>"}
```
判据：`HTTP/2 200`，`content-length: 0`，空响应体。实测自有账号连发 3 个均 200，耗时约 1.3–2.0s（后端真实走 Firebase 发信流程）。

### ② 反对照：不存在邮箱 → 404 USER_NOT_FOUND
同上请求，email 换成不存在的地址。
判据：`HTTP/2 404`，`{"message":"This player is not found","code":"USER_NOT_FOUND"}`（62B）。①/② 稳定二态 = oracle 成立。

### ③ CORS 预检：任意源可跨域
```http
OPTIONS /player/forgot-password HTTP/2
Host: api.peakplay.com
Site-Domain: play.peakplay.com
Origin: https://evil.example
Access-Control-Request-Method: POST
Access-Control-Request-Headers: content-type,site-domain
```
判据：`HTTP/2 204` + `access-control-allow-origin: *` + `access-control-allow-methods: GET, HEAD, PUT, PATCH, POST, DELETE`；实际 POST 响应同样带 ACAO:*。

### ④ 路由/响应源排除（防通配/伪造假阳性）
```
GET /player/forgot-password  → 404 {"message":"Route GET:/player/forgot-password not found","error":"Not Found","statusCode":404}
```
判据：路由仅注册 POST；同主机不存在路径返回的是 Fastify 通用 404 信封（无 `code` 业务字段），与②的业务 404 明显不同——②的 404 确为业务判定层给出，不是路由兜底。

### 边界行为（枚举脚本要注意的归一化）
- 查找**不区分大小写**：`QA6139.F3AAB655@EXAMPLE.COM` → 200。
- **无加号别名折叠、无 trim**：`user+probe@domain` 与带前置空格 → 404。枚举字典别加 `+tag` 变体，提交前别改写空白。
- **无即时限速**：同一自有邮箱连续 3 次无间隔请求均 200（未观测 429 / RESET_PASSWORD_EXCEED_LIMIT），但跨域批量枚举仍建议 ≥5s/req 节流并优先用不触发邮件的对照路径。

## 打法用法
1. 拿邮箱字典（可先从 Wayback/归档类泄露面捡已确认玩家邮箱）逐条 POST 判定：200 空体=玩家在库，404 USER_NOT_FOUND=不在。
2. 对已确认存在的邮箱可反复触发重置邮件（打扰/轰炸），或与注册/登录面其它 oracle 交叉验证。
3. 第三方页面可直接 fetch 跨域读响应（ACAO:*），受害者浏览器内批量打点。

## 失败时常见原因
- 403/拦包：缺 `Site-Domain` 头、用了默认 curl UA、或走了本地代理回 CDN 边缘——`--noproxy '*'` + `--resolve play.peakplay.com:443:44.206.54.23` + `Host: api.peakplay.com` 直连 ALB。
- 全部 404：先跑正对照（自有已注册邮箱）确认 oracle 在位；若正对照也 404，可能站点门（Site-Domain/Host）不对或判定层已修复。
- 全部 200：说明站点改成了统一响应（不再区分），oracle 失效，收手。
- 孤立 Firebase 账号判 404 是预期行为：判定层查玩家表，不是 Firebase Auth；不要把「Firebase 存在但玩家表无」误判为 oracle 失灵。
- 证伪条件：不存在邮箱也返回 200/空体，或存在邮箱返回 404，则枚举结论不成立（已在 6 个邮箱、多轮复现中排除）。

## 修复建议
统一存在/不存在的响应（一律 200 + 统一文案，HTTP 状态与响应体长度一致）；收紧 CORS（不回 ACAO:*，回显白名单 Origin）；对同源 IP/邮箱加触发限速（单位时间重置邮件上限）。