# Spring Boot 运维/文档面探测：nginx 精确匹配 403 vs 前缀剥离 whitelabel 404（判否法 + 侧线）

## 适用场景
前置 nginx + 独立 Spring 微服务（路径首段即服务名、前缀被剥离转发）的 API 网关域。目的：判定 actuator / swagger / api-docs 是否对外可达，并区分「nginx 拦了」还是「服务没开」——两者结论完全不同，直接决定要不要继续找源站直连。

## 前置条件
1. 过 CDN/bot 挑战：先 GET 主站收 `thrill-visitor-id` cookie（本例为 Fastly bot challenge，旁路配方见同目标 Fastly 挑战条目）；裸 curl 会被 request_denied。
2. curl_cffi chrome131 指纹（trust_env=False，直连不走本地代理）。
3. 可选：匿名通道 + 存活玩家 JWT 通道双跑，确认结果与鉴权态无关。

## 复现命令（python3 + curl_cffi）

```python
from curl_cffi import requests as r
S = r.Session(impersonate="chrome131", trust_env=False)
S.get("https://<主域>/")   # 收 visitor cookie
for p in ["/actuator/health", "/actuator/health?x=1", "/actuator",
          "/actuator/env", "/actuator/configprops", "/actuator/heapdump",
          "/actuator/mappings", "/v3/api-docs", "/v2/api-docs",
          "/swagger-ui/index.html",
          "/fiat/actuator/health", "/kyc/actuator/health",
          "/player-game-activity/actuator/health", "/referral/actuator/health"]:
    resp = S.get("https://api.<域>" + p)
    print(p, resp.status_code, len(resp.text), resp.text[:80])
```

## 判据（三态差分）
| 现象 | 结论 |
|---|---|
| `/actuator/health` 403 nginx HTML；加 `?x=1` 后同 URL 变 404 | nginx 对该路径做了**精确匹配级** deny（典型 LB 探活 IP 白名单）；上游该路径存在 |
| `/actuator/env` 等全部 404 nginx HTML | nginx 无路由 → 对外不可达（非服务关闭） |
| `/<svc>/actuator/health` 返回 Spring whitelabel `{"detail":"No static resource actuator/health.","status":404}` | 前缀被剥离转发到独立 Spring 服务，且该服务**未启用 actuator**；同理未启用 swagger |

「query 一加就 404」是本条最有复用价值的一发：location 精确匹配 `= /actuator/health` 才会出现，`location /actuator/` 前缀匹配会连 query 一起放行/拒绝，可据此直接读 nginx 路由结构。

## 失败时常见原因
- 裸 curl / 走本机代理 → CDN bot 层 403 request_denied，误判成「actuator 被拦」；
- 未先取主站 cookie → 同上；
- 把 whitelabel 404 当 nginx 404 → 误判「服务未启用」为「路由不存在」；看响应体：nginx 404 是 HTML 错误页，Spring whitelabel 是 JSON detail。
- 绕过尝试全部无效（实测，别再花时间）：尾斜杠 404、`//`、`/./`、大小写、`;.json`、X-Forwarded-For/X-Real-IP 127.0.0.1、X-Original-URL、POST/PUT、Host: localhost——nginx 层 403 不吃这些。

## 侧线（复用价值最高的两条）
1. nginx 精确 403 + query 变 404 的异常行为 = 大概率 LB 探活白名单。拿到 Fastly 后端真实源站 IP 后 `--resolve` 直连复测 `/actuator/health`，可能直接命中白名单放行返回 200 JSON。
2. 前缀剥离已证实（fiat/kyc/player-game-activity/referral 是独立 Spring 实例）→ 找到源站 IP 后可对每个服务逐一复测 actuator/api-docs。

## 证否条件（本结论作废）
未来从非浏览器指纹/IP 重放 `/actuator/health` 得 200 且返回 `{"status":"UP"}` JSON → 「403=deny 而非无路由」判定作废。