# SHELL-API 方法差异「路由存在性 oracle」（零凭据枚举隐藏端点）

## 适用面 / 指纹
- 产品：SHELL-API（New API / one-api 系定制 fork），已见 v33.2.7 / v33.3.1 / v33.3.2。
- 指纹：`GET /api/status` 返回 `{"success":true,"data":{...,"version":"33.x.x"}}`；错误信封统一为
  `{"error":{"message":"Invalid URL (METHOD /path)","localized_message":"","type":"invalid_request_error","param":"","code":""}}`；
  鉴权拒绝统一为 `{"code":"AUTH_REQUIRED","message":"You are not authorized to perform this operation"}`（158B）。
- 目标为直连源站高位端口（本例 `:3000` 明文 HTTP），**Host 必须钉真实 vhost**。
- 零账号零 Cookie；`curl -sk --noproxy '*'` 直连（走本机/平台代理会把 403/404 变成代理页，结论作废）；串行 ≥1.0s。

## 三态判据（单发即可定性）
| 观测 | 含义 |
|---|---|
| `404` + `Invalid URL (<METHOD> /path)`，体长 ≈ 131B + 路径长度（随路径线性变化） | 该「方法+路径」**未注册** |
| `401` / 158B `{"code":"AUTH_REQUIRED",...}` | 路由**已注册**，鉴权中间件前置拦截 |
| `200` / 业务码 | 已注册且**无需鉴权**（重点继续看业务语义） |

核心手法：**同一路径换方法**。`POST` 回 401 而 `GET` 回 404 ⇒ 该路径只注册了 POST，是真实隐藏端点；反之亦然。

## 必做校准（顺序不能省）
```bash
B=http://<源站IP>:<端口>; H='Host: <真实vhost>'
# 1) 未注册基线（换两条不同长度随机路径，确认体长线性）
curl -sS -o /dev/null -w '%{http_code} %{size_download}\n' --noproxy '*' -H "$H" "$B/api/zzrnd_bl_64722a"
curl -sS -o /dev/null -w '%{http_code} %{size_download}\n' --noproxy '*' -H "$H" "$B/api/zzrnd_bl_64722a_longer"
# 2) 已注册基线
curl -sS -w '\n%{http_code} %{size_download}\n' --noproxy '*' -H "$H" "$B/api/user/self"
# 3) 阴性对照（证明 401 不是所有 POST 都回）
curl -sS -X POST -H 'Content-Type: application/json' -d '{}' -w '\n%{http_code} %{size_download}\n' --noproxy '*' -H "$H" "$B/api/topup/batch"
```

## 口径陷阱（最容易踩死的一条）
`/api/user/*`、`/api/token/*` 等命名空间挂了**前缀中间件**：`GET /api/user/<任意单段>` 一律 401/158B，**不能**当路由存在证据。
- 反例：`GET /api/user/zz1` → 401/158B（假阳性）
- 解法 A：用**两段路径** `GET /api/user/zz1/zz2` → 404（绕过前缀精确匹配）
- 解法 B：只用 POST 判 `/api/user/*` 下的具体 action
- 反例：`POST /api/user/zzblank64722` → 404/140B（正常未注册）

## 已铺出的 bundle 外隐藏端点（示例，均 POST 401 / 同路径 GET 404）
| 路径 | 用途 |
|---|---|
| `/api/redis/get`、`/api/redis/delete`、`/api/redis/keys` | 缓存直读/删/键枚举 |
| `/api/fix_database` | 数据库修复 |
| `/api/data/truncate`、`/api/logDetail/truncate` | 数据/日志清空 |
| `/api/performance/{gc,clear_disk_cache,reset_stats}` | 运维动作 |
| `/api/topup/manual-repair/<id>` | 手工补单（资金！） |
| `/api/user/reset_redis_quota/<id>` | 额度重置 |
| `/api/user/admin_update_quota_expire_time`、`/api/user/batch/manage` | 批量额度管理 |
| `/api/user/transfer`、`/api/user/stripe/pay` | 划转/支付 |
| `/api/channel/sync/import/execute`、`/api/option/payment_compliance` | 渠道导入/支付合规开关 |

这些路径在前端 421 条 API 清单中**均不存在** ⇒ 证明该 oracle 能发现 bundle 之外的真实攻击面。

## 判据的证伪条件
- 未注册路径上出现 401/158B ⇒ 判据作废（说明有全局 401 兜底）；
- 已确认注册的路径上出现 404 `Invalid URL` ⇒ 判据作废；
- `/api/{user,token,...}` 下随机单段子路径不再统一 401/158B ⇒「前缀中间件」解释作废，需要重做基线。

## 失败时的常见原因
1. **打了 :443 边缘而不是 :3000 源站**：未知 `/api/*` 的 404 会被边缘缓存 7 天，还叠加 POST 不失效，容易把旧缓存当实时结论；用 `--resolve` 或直连源站 IP。
2. **只用单段路径判定**：被前缀中间件 401 骗成「存在」。
3. **只看状态码不看 body 长度/文案**：网关兜底页与真实 404 混淆。以 `Invalid URL (METHOD /path)` 原文 + 体长线性关系为准。
4. **并发/高频**：会触发限速；串行 ≥1s，40 发随机路径实测零 429。
5. **没带 Host**：源站按 vhost 分流，缺 Host 会落到默认站点（可能是 SPA 或 404），全盘假阴性。

## 影响边界
- 仅泄露「某路由是否存在」这一位信息，**不产出数据、不产出会话**，故定 low。
- 真实价值在暴露面测绘：可直接问服务端拿到除登录以外的全部资金/额度/缓存/DB 维护入口，一旦任一入口出现鉴权缺陷即可横向放大。