## 判型 oracle（单请求 1.9–2.4s，低噪声）
- 对 https://<relay>/<候选路径> 发 **POST 空体 `{}`**：
  - HTTP 404 + 0B + Server: nginx → 路径未挂载（阴性）
  - HTTP 405 + `Allow: GET,HEAD` + 0B → **路由存在但仅 GET**（阳性，唯一非 404 信号）
  - HTTP 400 + JSON `{"error":"body must be a PostSlate: ..."}` → 已挂载并进入处理器
- GET 侧无判别力：**任意路径恒 200、41B 纯文本 `Epicbox relay. Connect with a websocket.`**（nginx catch-all），不要用 GET 枚举。
- 例外：`/metrics` 前缀不走 relay，返回 nginx 原生 404 页（见下）。

## 已实测路由面（epicbox.nonkyc.io / 161.97.160.59:443）
| 路径 | 方法 | 响应 |
|---|---|---|
| /v1/info | GET | 200 442B JSON：challenge 模板 + epicbox_protocol 3.1.0 / identity / max_mailboxes_per_pull 64 / max_messages_per_mailbox 50 / max_wait_seconds 25 / redeliver_after_seconds 30 / challenge 1200s 单次 |
| /v1/info | POST | 405 Allow: GET,HEAD |
| /v1/post | POST | 400 JSON（PostSlate schema: from/to/str/signature） |
| /v1/pull | POST | 400 JSON（{mailboxes:[{address,challenge,signature}]}） |
| /health | GET/HEAD | 200 3B `ok\n` text/plain（公开健康检查，无信息泄露） |
| /health | POST/OPTIONS/PUT/DELETE | 405 Allow: GET,HEAD |
| /health/ | POST | 404（精确匹配，无尾斜杠变体） |
| 其余 96 个 /v1/<name>（inbox/outbox/status/healthz/metrics/debug/admin/register/mailbox/messages/ack/delete/subscribe/ws/fee/federation/peers/slate/blocks/... 及 peers/list） | POST | 全部 404 0B |
| 顶层 /inbox /status /version /admin /api | POST | 404 |
| 任意路径 | GET | 200 41B relay catch-all |

## 2026-11-18 补充（i12071：残余盲区封闭 + 深度二维度 + /metrics 异常）
- 顶层 POST /healthz、/livez、/readyz、/statusz → 404 + 0B（未挂载）。
- **/metrics 是 nginx 层唯一被特殊处理的前缀**：GET/HEAD/POST/OPTIONS `/metrics`、`/metrics/`、`/metrics/x` 一律 404 + 548B nginx 原生 HTML 404（`<center><h1>404 Not Found</h1></center>`），不落 relay catch-all；同期 /nginx_status、/stub_status、/prometheus、/server_status、/healthz 的 GET 全部落 41B catch-all。说明存在一个仅匹配 /metrics 的 location（可能指向未启动/已下线的 exporter 或显式 return 404），无数据回吐，非漏洞；若继续追可用 Host/SNI/端口/`%2e` 归一化差异确证上游是否可达。
- /health 方法矩阵：HEAD 200(3B)、GET 200(3B `ok\n`)；OPTIONS/PUT/DELETE/POST 全 405 + Allow: GET,HEAD。归一化：`GET //health` 200 ok（nginx merge_slashes 生效）、`GET /health?x=1` 200 ok、`GET /health/./` 200 + 41B catch-all（点段不归一化）、`POST //health` 与 `POST /health?x=1` 仍 405。结论：仅单一 GET/HEAD /health，无方法或路径变体。
- 深度二（参数化形态）：96 个 `/v1/<name>/x` POST 全 404 + 0B（重点 mailbox/x、messages/x、peers/x、user/x、slate/x 均阴性）；`/v1/pull/abc123`、`/v1/info/x`、`/v1/pull/`、`/v1/info/` 全 404 + 0B。对照 `POST /v1/pull {}` → 400 JSON 93B、`POST /v1/info {}` → 405。
- 至此 epicbox 路由面（含参数化形态）彻底封死，无需再做签名语义测试。

## 2026-11-19 复核（i12236：/metrics location 语义与 vhost 作用域，残余线索收口）
- 段边界与大小写：`^/metrics(/|$)`、case-sensitive。404（548B）命中：`/metrics`、`/metrics/`、`/metrics/x`、`/metric%73`、`/metrics%2F`、`//metrics`（merge_slashes）；**不命中、落 41B relay**：`/metricsz`、`/metricsx`、`/metrics.json`、`/metrics%2e`、`/Metrics`、`/METRICS`。即既有精确 `= /metrics` 又有 `/metrics/` 前缀，绝不是裸前缀 `/metrics`。
- 响应恒为 nginx 库内置 404 页：identity 548B / 默认 gzip Content-Length 170（解压同 548B）/ HTTP1.0 548B，三者 sha256=d4651721…；与任何同 nginx 的随机路径 404 逐字节相同。query（?target=、?job=）与 `Accept: application/openmetrics-text` 不改变行为。GET/HEAD/POST/OPTIONS 全 404；TRACE → 405 552B，但 TRACE 随机路径同 405 → 属 server 级，非 location 特性。
- 无 upstream 证据：全程无 502/504、无上游 Server/X-* 头，仅 Server: nginx。行为等价于 `return 404;` 或 `internal;` 的内部指标端点（external 请求得 404），两者从外部不可区分，但都不可达数据/版本。**不要再尝试编码/归一化绕过**（已穷尽：%73、%2e、%2F、//、点段）。
- vhost 作用域：`Host: epiccash.nonkyc.io` + `/metrics` → 548B，与 epiccash 自身随机路径 404 逐字节相同（且 Host: epiccash + `/` → 27B "EpicCash deposit server OK"，证明 Host 选 vhost 生效）→ epiccash 上无 /metrics location。`Host: nope-*.invalid` 落 epicbox 默认 server（随机路径 41B relay + /metrics 404）→ location 属 epicbox/default server 块。
- 数据修正：epiccash vhost 的 nginx 404 实测是 **548B**（不是 146B）；nonkyc 上的页面指纹实际只有 relay 41B 与 nginx 默认 404 548B 两类。
- 结论：/metrics 残余线索零信息价值，epicbox Web 面收口。

## 尾巴
- GET /v1/info/ 带尾斜杠 3/3 稳定 200/41B；此前观测到的 TLS UNEXPECTED_EOF 属代理/边缘瞬时抖动，非路由异常（同轮一次 POST 也曾瞬时 SSLEOF）。
- Host 头换 epicbox/nonkyc.io/161.97.160.59/api/www/localhost → GET / 全部同一 41B 文本，nginx 默认 server 无 vhost 分化。
- POST 未知路径统一 404+0B；GET 未知路径统一 41B 文本（唯 /metrics 前缀例外，见上）。
- 旁线（未审计）：epiccash.nonkyc.io 与 epicbox 同 nginx 实例、Host 头选 vhost，根路径 27B "EpicCash deposit server OK" 是独立存款服务，其路由面从未审计。

## 用法
遇到同款 epicbox/Grinbox 中继：先用 POST 空体字典（≤120 请求、间隔≥2.6s）快速封路由面，再只对 405/400 的命中点做签名语义测试；不要用 GET 枚举，不要重复 fuzz /v1/{info,post,pull}、/health 方法矩阵、/v1/<name>/<id> 深度二形态或 /metrics 的编码/vhost 变体（均已知阴性）。