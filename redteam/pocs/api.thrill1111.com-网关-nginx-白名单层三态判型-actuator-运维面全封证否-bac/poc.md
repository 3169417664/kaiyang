# api.thrill1111.com 运维面测绘：nginx 白名单层三态判型 + actuator 全封证否 + backoffice 管理前缀发现

## 0. 前置（本目标特殊性）
- 业务 API 挂在 Fastly（bot challenge）之后：必须 curl_cffi chrome131 + 同会话先 GET https://thrill1111.com/ 收 thrill-visitor-id cookie（或 GET /v1/auth/state 预热），裸 curl 一律 403 {"error":"request_denied"}。
- 鉴权基线：creds.json 自号 Bearer（probesr7uahzk@mail.net，30 天 JWT）GET /v1/wallets?fiatCurrency=USD → 200（token 哨兵）。
- 第一层路由分发是 **nginx 白名单**，不是网关：白名单外的任何首段前缀由 nginx 本地回 548B 默认 404 HTML 页（含 MSIE padding 注释），根本不转发到上游。kb#4669 的「网关 503 Unable to find instance」差分在本目标不适用（网关前面还有 nginx）。

## 1. 三态判型表（GET /<prefix>/__i2817x__ 实测，间隔 3.5s）
| 形态 | 特征 | 语义 |
|---|---|---|
| NGINX404 | 404 + 548B `<center>nginx</center>` HTML | 前缀不在 nginx 白名单，未转发（不可判"服务不存在"，只判"公网入口不存在"） |
| SVC404 | 404 + RFC 7807 `{"detail":"No static resource __i2817x__.","instance":"/__i2817x__","status":404,"title":"Not Found"}` | **已转发到上游 Spring 服务**，instance 字段已剥首段前缀 = StripPrefix=1 |
| NGINX403 | 403 + 548B nginx HTML | nginx 精确 deny 规则（反证运维面显式封堵该路径） |

实测词表 12 前缀 + 2 基线（共 14 发）：
- SVC404（已转发）：`/transfer/`（已知业务）、**`/backoffice/`**、`/kyc/`
- NGINX403（精确封堵）：`/admin/`（含 `/admin/actuator` 子路径）
- NGINX404（白名单外）：internal / moderation / risk / fraud / payment / payout / ledger / merchant / settlement / zzz 随机基线 / `/api/moderation/`（与 #2743 的 /api/v2/moderation/* 404 同形态）

## 2. #2743 遗留语义定性
/api/v2/moderation/* 的 nginx 404 = **路由不存在（nginx 白名单外）**，不是「服务存在但路径不存在」。

## 3. actuator / 运维面证否矩阵（47 发总预算内）
- 网关主域：/actuator、/api/actuator、/actuator/metrics、/actuator/metrics/http.server.requests、/actuator/gateway/routes、/actuator/env、/actuator/mappings、/actuator/heapdump → 全部 NGINX404（未转发，kb#4671 的 metrics 拓扑直读路线不可用）；匿名与自号 Bearer 双视角零差异（nginx 层拦截与鉴权无关）。
- /actuator/health → NGINX403（唯一精确封堵的 actuator 路径）。变体：`/actuator/health/`（尾斜杠）→ NGINX404；`//actuator/health`（双斜杠，merge_slashes 归一）→ 403；`/api/../actuator/health`（../ 被 nginx 请求阶段归一化）→ 403 —— **该 nginx ACL 无法经路径变体穿越**。
- 已转发三服务（transfer/kyc/backoffice）各自 `/actuator`、`/actuator/health`、`/v3/api-docs`、`/swagger-ui.html` → 全部 SVC404 "No static resource <path>." = 上游 actuator 与 springdoc 均未开启。
- 结论：无 CVE-2022-22947 判据入口（/actuator/gateway/routes 不可达），无 env/heapdump 密钥面，2661 密钥缺口不能走本机运维面。

## 4. 证伪条件
若 nginx 配置变更后 /actuator/* 返回非 548B 形态（RFC7807/actuator JSON/_links），或 /backoffice/actuator/* 出现 200/UP，或 /admin/ 403 变 404，则本证否作废需重测。

## 5. 给后续 worker 的缺口
/backoffice 上游服务业务端点未知（前端 182 chunk 无 backoffice 字面量，路径运行时不出现）：管理面端点枚举需另找入口（JS 运行时 hook、/backoffice 常见路径字典、api.thrill.com 姊妹域对照）。原始日志 /opt/artex/data/tasks/21/i2817/probe_log.jsonl。