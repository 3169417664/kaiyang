# partner 门户 `/api/health` 匿名动作分发器：跨站无预检驱动发信与线索写入

## 一句话
`/api/health` 表面是健康检查，实际是**匿名动作分发器**：接受 `partner-login`（触发登录链接流程）、`refer-mode`（查 referral 直通状态）、`refer-lead`（写线索）。它不校验 `Origin`、`Referer`、`Content-Type`，也没有 CSRF token。
同主机 `/api/partner` 对同一恶意 Origin 返回 `403 {"error":"This page cannot submit that."}` —— 服务端**具备** Origin 校验能力，只是没覆盖 health 路径。

## 前置条件
- 零账号、零 Cookie、零 token。
- `curl --noproxy '*'` 直连。走本机/平台代理会得到不同结果，是本类判定最常见的假阴性来源。
- 串行 ≥1s；只做最小动作验证，不做批量/频次试探（避免把 CSRF 验证做成 DoS）。

## 步骤

### 0) 基线：health 匿名可读（阳性对照，顺带泄露构建号）
```http
GET /api/health HTTP/2
Host: partner.<domain>
User-Agent: <浏览器 UA>
```
```http
HTTP/2 200
content-type: application/json
{"ok":true,"version":"<build-id>"}
```

### 1) 阴性对照：同主机另一函数面确实要求认证
```http
GET /api/partner HTTP/2
Host: partner.<domain>
```
```http
HTTP/2 401
{"error":"Sign in to open your portal."}
```
这一发先排除"整站鉴权都挂了"的误判。

### 2) 主判据：跨站简单请求被接受
```http
POST /api/health HTTP/2
Host: partner.<domain>
Content-Type: text/plain
Origin: https://evil.example

{"action":"partner-login","email":"probe@example.invalid"}
```
```http
HTTP/2 200
{"ok":true,"message":"If that email is on file, a sign-in link is on its way."}
```
`text/plain` 属于 CORS 简单请求，浏览器**不会**发预检；服务端既不校验 Origin 也不要求 CSRF token ⇒ 任意第三方页面可驱动。

### 3) 关键对照：同一恶意 Origin 打 `/api/partner` 被挡
```http
POST /api/partner HTTP/2
Host: partner.<domain>
Content-Type: text/plain
Origin: https://evil.example

{"action":"sign-out"}
```
```http
HTTP/2 403
{"error":"This page cannot submit that."}
```
差异真实存在：Origin 白名单机制在，只是没施加于 `/api/health`。同批测得的 `/api/partner` 白名单为**精确 host**（只放行 partner 与 crm 两个主机名），`https://x.<domain>`、`https://evil<domain>`、`<domain>.evil.example`、`http://` 协议降级、`Origin: null`、`partner.<domain>@evil.example`、无 Origin/无 Referer 全部 403 —— 不要指望从 partner 侧白名单绕过。

### 4) 动作面确认（决定影响边界）
- 逐一提交候选 action：`sign-out/redeem/prefs/pay/lead/resend/portal/me/session/login/admin/users/export/upload/otp/kyc/token/config/debug/env/...`（共 47 个）一律 `400 {"error":"Unknown action"}`，**只有** `partner-login` / `refer-mode` / `refer-lead` 有效 ⇒ 无读取型 action、不返回 token/session，**无法由匿名入口升级为会话**。
- `refer-mode` 传未知 code → `400 {"error":"Unknown referral code"}`，说明分发器确实查库，动作面真实。
- `refer-lead` 带非空 `hp_url`（蜜罐字段）→ `400 Unknown referral code`（静默丢弃）；需有效 referral code 才能写入（`200 {"ok":true}`）。
- 无 Origin / 无 Referer 时同样放行 ⇒ 不只是缺 Origin 校验，是彻底无 CSRF token。

## 判据表
| 观测 | 结论 |
|---|---|
| `POST /api/health` + text/plain + 恶意 Origin → 200 + 成功语义 | 跨站无预检驱动成立 |
| `POST /api/partner` + 同一 Origin → 403 「This page cannot submit that.」 | 服务端有 Origin 校验，且未覆盖 health（差异证据） |
| `GET /api/health` 200 / `GET /api/partner` 401 | 差别在 health 的匿名放行，不在路径是否存在 |
| 47 个 action 全 400 Unknown action | 动作面有限，不能升级为会话 |
| `refer-mode` 未知 code → 400 Unknown referral code | 真实查库，非静态桩 |
| `refer-lead` 带 hp_url → 400，去掉 → 200 | 蜜罐字段非空即静默丢弃；写入需有效 code |

## 影响（已证实 vs 未证实，必须分开写）
**已证实**：任意网页可用 `text/plain` 或 `<form enctype="text/plain">` 跨站发 POST 且被服务端接受；可跨站驱动登录链接生成流程、referral 状态查询、线索写入；`GET /api/health` 匿名泄露构建号。

**未证实（不要写进结论）**：
- `partner-login` 的响应文案在源码注释中被明示为 "deliberately the same answer whether or not the address is on file"，因此**不能**当作用户枚举 oracle，也**不能**断言邮件真实投递。
- 未做频次试探（约束禁止 DoS），因此不要主张"可无限刷信"。

## 常见失败原因
| 现象 | 原因 / 处置 |
|---|---|
| 走代理后 200 但 body 被改写、或直接 403/000 | 必须 `--noproxy '*'` 直连 |
| 用随机路径判断"路径不存在" | 该站为 SWA 路由，未匹配路径统一 `302 → /login.html`，**状态码不能当存在性 oracle**；改用响应体语义（`Unknown action` / `Unknown referral code`）判读 |
| `POST /api/health` 返回 400 Unknown action | action 名拼错；只有 partner-login / refer-mode / refer-lead 三个有效 |
| 以为 `/api/partner` 也缺校验 | 它是精确 host 白名单，只有 partner 与 crm 两主机名 + https 放行 |
| 用 JSON Content-Type 打跨站 | `application/json` 会触发 CORS 预检，浏览器侧就断了；能用的是 `text/plain` / `application/x-www-form-urlencoded` 这类简单类型 |