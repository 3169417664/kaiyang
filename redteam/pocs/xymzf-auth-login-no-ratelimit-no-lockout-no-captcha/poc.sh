# 客服/商户共用登录口 POST /api/v1/auth/login 的认证反自动化控制缺失

## 一句话
该登录接口把「有没有验证码」做成了客户端选择：请求体不带 `captcha_id`/`captcha_code`
就完全不做人机校验，直接进入口令比对；同时口令错误既不计失败次数、也不锁定、
不加退避、不返 429 —— 同一源 IP 可无限量在线猜口令。

## 前置条件
- 目标 443 可达，**零账号 / 零 Cookie / 零 Token**。
- **必须直连**：`curl --noproxy '*'`，或 python `build_opener(ProxyHandler({}))` / `requests(trust_env=False)`。
  本机 mitm 代理会改写响应体长度，走平台代理对该域可能 TLS EOF（`000`）→ 全阴性假结论。
- 串行，间隔 ≥3.4s；合规配额：单入口 ≤50 发、≤5 分钟，够定性即停。
- 已知表单页：`GET /admin/login`（仅用于确认接口路径与参数名，登录本身走 JSON API）。

## 请求形态

```http
POST /api/v1/auth/login HTTP/1.1
Host: <host>
Content-Type: application/json
Origin: https://<host>
Referer: https://<host>/admin/login

{"username":"<u>","password":"<p>","remember_me":false}
```

注意：**不携带** `captcha_id` 与 `captcha_code` 这两个键（整个键省略，不是空串、不是 null）。

## 判据（三层，缺一层就会误判）

### 1) 失败基线 —— 证明「无验证码闸门」且「口令比对真的执行了」
```bash
curl -sk --noproxy '*' -A "$UA" -X POST "https://<host>/api/v1/auth/login" \
  -H 'Content-Type: application/json' -H "Origin: https://<host>" \
  -H "Referer: https://<host>/admin/login" \
  --data-binary '{"username":"probe_nouser_9309","password":"Probe!Pass123","remember_me":false}' \
  -D - | cat
```
实测期望：
```
HTTP/1.1 401
{"code":401,"message":"用户名或密码错误","success":false}      # 恰 49 字节
```
判定：
- 不是 `400 请输入验证码` / `400 验证码错误或已过期` ⇒ 验证码闸门根本没生效；
- 49B 固定话术说明请求已进入账号/口令比对分支（不是参数校验、不是 404、不是 WAF 页）；
- 话术对「用户不存在」与「口令错误」完全一致 ⇒ **不构成用户名存在性 oracle**（这点要和
  「可枚举账号」的登录口区分开，写报告时不能夸大）。

### 2) 反自动化控制 —— 有界串行重放看三项
同一源 IP 串行 3.4s/发，重放包含基线的 45 发（15 个用户名 × 同名 / 同名+123 / 站点派生口令）：

| 观测项 | 判定阈值 | 实测 |
|---|---|---|
| 状态码/长度分布 | 应出现 429 或分化 | `{(401,49): 45}` 唯一值，零分化 |
| 限流响应头 | `Retry-After` / `X-RateLimit-*` / `RateLimit-*` | 全程 0 出现 |
| 429 次数 | > 0 | 0 |
| 单发耗时 | 应随次数阶梯上升（tarpit/退避） | 0.29–3.23s，无趋势 |
| 账号锁定 | 应出现锁定话术 | 无，同一账号反复失败仍回 49B |
| 验证码升级 | 失败若干次后应要求 captcha | 无，省略 captcha 键始终可行 |

**三项（无 429 + 无限流头 + 无延迟增长）同时成立**才判「零频控零锁定」；
只看到「没有 429」不够 —— 有的系统用 200 + 业务码表达失败，要用 body 长度/md5 一起看。

### 3) 成功判据（阳性对照，防止「200 也算失败」的误判阴性）
命中必须是 **200 且 body 含 `data.token` / `data.access_token` / `data.refresh_token`**：
```json
{"code":200,"message":"登录成功","data":{"token":"eyJ...","refresh_token":"eyJ...","expires_in":86400}}
```
本轮 45 发全部 401/49B，`hit=0`，故为「防护缺失」而非「已猜中口令」。

## 常见假阴性 / 坑
1. **走代理**：`curl` 不带 `--noproxy '*'` 或 python 没关 `trust_env`，响应被改写 / TLS EOF → 全 000，
   最常见的一类假结论。
2. **传 `captcha_id:""`**：那是另一条分支（空串短路，见 kb#29377），与本条的「整键省略」不同路径；
   两条都要试，但结论要分开写。
3. **只打 5~10 发**：可能落在阈值触发窗口之前，至少 30~45 发、覆盖 ≥2 分钟。
4. **漏 Origin/Referer**：部分边缘 WAF 直接 403/520，误判「已修复」。
5. **把 401 当接口坏了**：49B 统一话术恰是「口令比对已执行」的正证。
6. **误报成「账号存在性泄漏」**：本口失败话术统一，无 oracle，别写进影响面。

## 与同站其他条目的关系（避免重复造条目）
- `kb#29377`：`/api/v1/merchant/{register,login}` 的 `captcha_id` 空串短路（captcha 本身可跳过，
  注册可零人机验证建号）。**利用点是「验证码可绕过」，端点是 merchant 前缀。**
- 本条：`/api/v1/auth/login`（客服/商户共用）**压根没有装配服务端验证码/频控/锁定**，
  利用点是「登录面零反自动化控制」。两条端点不同、判据不同、修复项不同，可同时存在。

## 影响与边界
- 影响：该后台口令可被无限量在线验证（在合规配额内可做有界弱口令验证），
  一旦口令命中即可获得后台会话；对「弱口令运维习惯」的目标是主要立足点来源之一。
- 边界：**仅证明认证面控制缺失**；45 发全阴 ≠ 口令不存在、≠ 已取得后台/业务数据权限。
- 修复建议（写报告用）：服务端强制 captcha（不接受「缺键即跳过」）、失败计数按账号 + 源 IP 双桶、
  指数退避 + 429/Retry-After、连续失败锁定并告警、成功/失败统一话术但带内部审计。