# smart-money-api 健康检查 + Swagger 双面零鉴权（NestJS）

## 0. 适用面

- 目标形态：nginx 前置 + NestJS 后端，接口前缀统一 `/api/v1/`，Swagger 挂在 `/api/docs`。
- 服务自述名：`smart-money-api`（OpenAPI info.title = `Smart Money Monitor API`，version `0.1.0`）。
- 实测源站：`38.255.16.197:443`，证书 CN = `api-smartmoney.yjtech.xyz`。
- **同一源站承载多个品牌 vhost，全部命中同一 NestJS 实例**（见第十节）：
  - `Host: api-smartmoney.yjtech.xyz`（证书域名）
  - `Host: bei-bei.shop`（另一品牌；可绕 Cloudflare 直连源站）
  - `Host: <客户主站域名>` → 138B nginx 404（落到同机另一个 vhost，别用这个）
  - 无 Host / 随机 Host → 正常 200
- 全程零账号 / 零 Cookie / 零 Token，只读 GET。
- 最稳姿势：`--resolve <证书域名>:443:<源站IP>` + `-k`。

## 1. 主判据：GET /api/v1/health

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl --noproxy '*' --resolve api-smartmoney.yjtech.xyz:443:38.255.16.197 -k -sS -A "$UA" -D - \
  "https://api-smartmoney.yjtech.xyz/api/v1/health"
```

实测响应（HTTP/2 200，content-type: application/json，content-length 901~903）：

```json
{"success":true,"message":"OK","data":{
  "service":"smart-money-api",
  "status":"degraded",
  "checkedAt":"2026-11-12T16:01:xx.xxxZ",
  "components":[
    {"key":"postgres","status":"healthy","latencyMs":15,"message":"Database connection is reachable."},
    {"key":"redis","status":"healthy","latencyMs":5,"message":"Redis ping succeeded."},
    {"key":"rpc","status":"degraded","message":"No enabled RPC endpoints configured."},
    {"key":"queues","status":"degraded","message":"65 failed jobs need recovery."},
    {"key":"telegram","status":"healthy","latencyMs":464,"message":"Bot token is valid."}
  ]}}
```

值得记的响应头：

```
server: nginx
access-control-allow-credentials: true
vary: Origin
content-security-policy: default-src 'self'; ... ;object-src 'none'
strict-transport-security: max-age=31536000; includeSubDomains
etag: W/"388-..."
cache-control: no-cache
```

`vary: Origin` + `access-control-allow-credentials: true` 通常意味着存在按 Origin 回显的 CORS 逻辑（本条目未对该点做访问控制验证，仅记录为后续可查面）。

## 2. 阴性对照（必做，防止把 SPA 兜底当漏洞）

同一主机、零 Cookie，下列路径全部 404 且为 NestJS 标准 404 JSON（69~82B）：

```
/healthz  /api/health  /metrics  /status  /actuator/health
/v1/health  /api/v1  /login  /admin  /swagger  /swagger-ui
/api-docs  /docs  /docs-json  /api/v1/docs  /api/v1/openapi.json
```

```json
{"message":"Cannot GET /healthz","error":"Not Found","statusCode":404}
```

`/v1/health` 404/72B 与 `/api/v1/health` 200/901B 的状态码 + 长度双分叉，
说明后者是显式注册的真实 handler，不是前端兜底。

## 3. 扩展面：同机 Swagger 全清单

```bash
curl --noproxy '*' --resolve api-smartmoney.yjtech.xyz:443:38.255.16.197 -k -sS "https://api-smartmoney.yjtech.xyz/api/docs"       # 200 3126B Swagger UI
curl --noproxy '*' --resolve api-smartmoney.yjtech.xyz:443:38.255.16.197 -k -sS "https://api-smartmoney.yjtech.xyz/api/docs-json"  # 200 13954B openapi 3.0.0
```

`/api/docs-json` 内容要点：
- `info`: `{"title":"Smart Money Monitor API","description":"REST API for wallet tracking, smart-money signals, and alerts.","version":"0.1.0"}`
- `components.securitySchemes.bearer`: `{"scheme":"bearer","bearerFormat":"JWT","type":"http"}`
- `paths`: **73 条**，覆盖 alerts / auth / referrals / admin / dashboard / events /
  feedback / onboarding / public-market / queues / settings(telegram,rules,rpc,collector) /
  signals / subscriptions / tokens / wallet-discovery / wallets。
- 注意：`securitySchemes` 定义了 bearer，但 73 条 operation **全部未声明 security**，顶层也无全局 security
  —— 这只是"契约没写"，**不代表接口真的免鉴权**（见第 5 节实测）。

管理面与外运面完整清单（供后续访问控制验证/弱凭据验证按图索骥）：

```
GET   /api/v1/admin/overview
GET   /api/v1/admin/users
GET   /api/v1/admin/users/{id}
PATCH /api/v1/admin/users/{id}/permissions
PATCH /api/v1/admin/users/{id}/subscription
GET   /api/v1/admin/audit-logs
PATCH /api/v1/admin/subscriptions/{code}
GET   /api/v1/admin/referrals/withdrawals
GET   /api/v1/queues/metrics
GET   /api/v1/queues/failed
POST  /api/v1/queues/{queue}/failed/retry
DELETE/api/v1/queues/{queue}/failed
GET   /api/v1/settings/telegram      PATCH /api/v1/settings/telegram
POST  /api/v1/settings/telegram/test
GET   /api/v1/settings/rpc           PATCH /api/v1/settings/rpc
GET   /api/v1/settings/collector     PATCH /api/v1/settings/collector
GET   /api/v1/settings/rules         PATCH /api/v1/settings/rules
GET   /api/v1/auth/users/{id}/role
POST  /api/v1/subscriptions/orders/{id}/checkout
POST  /api/v1/referrals/withdrawals
```

## 4. 双路一致性核验（排除 CDN/WAF 误配）

```bash
# 直连源站
curl --noproxy '*' -k -sS --resolve api-smartmoney.yjtech.xyz:443:38.255.16.197 \
  https://api-smartmoney.yjtech.xyz/api/docs-json | md5sum
# 经 Cloudflare（解析到 CF 边缘，看响应头 server: cloudflare / cf-ray）
curl --noproxy '*' -sS https://api-smartmoney.yjtech.xyz/api/docs-json | md5sum
```

本目标两侧 md5 均为 `5106a95490a2ac96fa3c38641f4acf96`（size 13954），
响应头 `server: cloudflare`、`cf-ray: a596bf21cb71e587-DFW`。
md5 一致 → 该暴露在 CF 与源站双侧成立，不是 CDN 误配或单点缓存假象。

## 5. 鉴权边界实测（只读对照）

| 路径 | 结果 |
|---|---|
| `/api/v1/queues/metrics` | 401 / 78B `{"message":"Bearer token is required",...}` |
| `/api/v1/admin/overview` | 401 / 78B 同上 |
| `/api/v1/admin/users` | 401 / 78B |
| `/api/v1/admin/audit-logs` | 401 / 78B |
| `/api/v1/settings/{telegram,rpc,collector}` | 401 / 78B |
| `/api/v1/auth/me` | 401 / 78B |
| `/api/v1/alerts` `/api/v1/wallets` `/api/v1/signals` `/api/v1/dashboard/operations` | 401 / 78B |
| `/api/v1/public/market/overview` | 200 / 13763B，公开链上事件数据（非泄露，作对照） |

结论：业务面鉴权是严的（统一 `Bearer token is required` 78B），本条不是访问控制绕过，
而是**诊断面未纳入鉴权**导致的拓扑与接口地图前置公开。

## 6. 判据速查

- 命中：`200` + `application/json` + body 含 `data.service` 与 `data.components[].key`
  （postgres/redis/rpc/queues/telegram 之一即算）。
- 未命中：任一 `/healthz|/api/health|/metrics|/v1/health` 404 + `{"message":"Cannot GET ..."}`。
- 若返回 138B `text/html` 的 nginx 404 → 你带错了 Host（落到了别的 vhost），改「无 Host / 随机 Host / 证书域名 --resolve / 已知品牌域名」。

## 7. 常见假阴性 / 坑

1. **走代理**：必须 `--noproxy '*'`（或 requests `trust_env=False`），否则响应被改写/不落流量，全阴性。
2. **不带 `-k`**：直连 IP 时证书 CN 不匹配，TLS 直接失败；用 `-k` 或 `--resolve <证书域名>:443:<IP>`。
3. **带错 Host**：`Host: <客户主站域名>` → 138B nginx 404（同机多 vhost）；无 Host / 随机 Host / 证书域名均 200。
4. **探错前缀**：`/health`、`/healthz`、`/api/health` 全 404，真实路径是 `/api/v1/health`。
5. **只测一个路径就下结论**：健康检查命中后必须做 404 基线，否则无法排除 SPA 兜底。
6. **别把 queues 的失败任务当成可操作目标**：`/api/v1/queues/**` 全 401，retry/clean 是写操作，只可记录不可盲试。
7. **别把「有地图」当「有数据」**：docs-json 只是暴露面清单，admin/* 实际读取仍需 Bearer。

## 8. 拿到之后怎么用（复用指引）

- `data.service` + `components[]` 直接给出内侧依赖清单：有 Postgres/Redis 说明存在独立数据层
  （本服务不对外暴露 5432/6379，但确认了它的存在与实时可达性）。
- `queues` 的失败任务计数是一条运维面线索：说明存在 BullMQ 队列与重试/清理接口，
  这些接口在 `/api/docs-json` 里全部可查，可作为后续弱凭据/会话验证的靶点清单。
- `telegram: Bot token is valid` 证明配置了真实机器人（**仅回显有效性，不回显令牌本体**），
  可用于判断该实例是生产态而非空壳演示站。
- `/api/docs-json` 与健康检查同属「诊断面未鉴权」，命中一个就顺手打另一个；
  本类部署的实际路径是 `/api/docs` + `/api/docs-json`，不是常见的 `/swagger`、`/api-docs`、`/docs`。
- 管理面清单里的 `PATCH /api/v1/admin/users/{id}/permissions`、`PATCH /api/v1/admin/subscriptions/{code}`、
  `POST /api/v1/subscriptions/orders/{id}/checkout`、`POST /api/v1/referrals/withdrawals` 是资金/权限链路上的
  关键写点，后续做访问控制验证时按此顺序排队，且必须先确认是测试授权范围再动写操作。

## 9. 证据落盘（原始）

- `/root/artex/data/tasks/220/i102833/api_v1_health.json`（902B 原始健康响应）
- `/root/artex/data/tasks/220/i102833/openapi.json`（13954B OpenAPI 3.0.0）
- `/root/artex/data/tasks/220/i102833/probe_raw{,2,3}.txt`（25+ 条 404 对照与 Host 分档原始报文）
- `/root/artex/data/tasks/220/i102833/probe_authz.txt`（401 鉴权边界实测）
- 任务 i113798（finding_id=3095）：CF 双路 docs-json md5 = 5106a95490a2ac96fa3c38641f4acf96

---

## 十、同源站多 vhost：`Host: bei-bei.shop` 命中同一实例且可绕 Cloudflare 直连（2026-11-13 新增）

同一源站 `38.255.16.197:443` 上另有一个品牌 vhost `bei-bei.shop`，指向**同一个** `smart-money-api`（NestJS）实例；
其公网解析走 Cloudflare（104.26.12.213 / 172.67.68.1），但用 `--resolve` 钉源站即可完全跳过 CF 前置。

### 10.1 三步取证（零 Cookie / 零 Authorization，串行 ≥3s）

```bash
SRC=38.255.16.197; H=bei-bei.shop
C="curl -sk --noproxy '*' --resolve $H:443:$SRC"

# ① 源站基线：随机路径回 NestJS 原生 404（不是 nginx 页、不是 CF 页）⇒ 命中源站本体
$C "https://$H/zz-rand-801-28162-qx7" -w '\n[%{http_code} %{size_download}]\n'
#   期望 404 / 84B
#   {"message":"Cannot GET /zz-rand-801-28162-qx7","error":"Not Found","statusCode":404}

# ② 零凭据完整 OpenAPI 契约
$C "https://$H/api/docs-json" -w '\n[%{http_code} %{size_download}]\n'
#   期望 200 / 13954B / application/json；info.title="Smart Money Monitor API"；paths 共 73 条

# ③ 零凭据健康检查（基础设施拓扑）
$C "https://$H/api/v1/health" -w '\n[%{http_code} %{size_download}]\n'
#   期望 200 / 903B；data.service=smart-money-api、status=degraded；
#   components: postgres healthy(8ms) / redis healthy / rpc degraded("No enabled RPC endpoints configured.")
#               / queues degraded("65 failed jobs need recovery.") / telegram healthy("Bot token is valid.")

# ④ 对照：业务面确有鉴权（证明 docs/health 的 200 是选择性遗漏，不是全线裸奔）
for p in /api/v1/admin/users /api/v1/admin/overview /api/v1/admin/audit-logs /api/v1/signals \
         /api/v1/wallets /api/v1/queues/failed /api/v1/settings/rpc; do
  $C "https://$H$p" -o /dev/null -w "$p %{http_code} %{size_download}B\n"
done
#   期望全部 401 / 78B {"message":"Bearer token is required","error":"Unauthorized","statusCode":401}
```

### 10.2 额外价值
- **CDN 绕过**：`--resolve <品牌域>:443:<源站IP>` 直接打源站，跳过 Cloudflare，
  避免边缘缓存/挑战页对判据的干扰（同一 docs-json 两侧 md5 一致，见第 4 节）。
- **多品牌同源识别**：一个源站 IP 上多个品牌 vhost 复用同一后端实例时，
  任取一个可直连的品牌域都能拿到同一份契约与健康拓扑 —— 换品牌不必重新摸底。
- **`/api/v1/health` 的 `rpc` 组件**在本轮为 `degraded: No enabled RPC endpoints configured.`
  与第 1 节 16:01 UTC 采样（无 rpc 项）不同，说明组件列表随实例状态动态变化，属正常。

### 10.3 边界（不超卖）
- 已证实：零凭据可读完整 OpenAPI 契约与 Swagger UI、可读后端组件健康拓扑与失败作业计数。
- **未证实**：未从 docs/health 取到任何用户/订单/钱包业务数据（业务面全部 401）；未创建账号、未调 redeem 类写面。