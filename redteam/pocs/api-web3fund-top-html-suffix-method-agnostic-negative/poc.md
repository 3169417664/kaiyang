# api.web3fund.top：后缀 permitAll × 方法无关映射 = 阴性

## 结论
`/**/*.html`（实测 **`/**/*.svg` 同样**）permitAll 能让请求穿过 Spring Security，但**不能**让未认证 GET 执行到 admin 写控制器：
- 末段是 `@PathVariable` 的 4 族写路由 → handler 命中但方法级限定为 PUT/DELETE，GET 回 **405 + Allow: PUT, DELETE**（无控制器逻辑执行、无数据回显）。
- 末段是固定字面量的 4 条写路由 → `.html` 原样进 URI，MVC 无 handler，回 BasicErrorController **404**。
因此「handler 是未限定方法的 @RequestMapping」这一假设被否证。

## 实测矩阵（2026-11-12T06:11:58–06:12:12 +08:00，intent#43955，20 发）
前置：`curl -sS --noproxy '*' -k --path-as-is -m 20 -A "$ARTEX_UA"`，无 Cookie/Authorization，全 GET，间隔 0.4s，单发不重试。

| 路由（bundle 原文方法/路径） | 无后缀 | +.html | +.svg |
|---|---|---|---|
| /api/admin/users/{address} | 401 0B | 405 161B allow: PUT, DELETE | 405 160B allow: PUT, DELETE |
| /api/admin/announcements/{id} | 401 0B | 405 128B allow: PUT, DELETE | 405 127B allow: PUT, DELETE |
| /api/admin/banners/{id} | 401 0B | 405 122B allow: PUT, DELETE | 405 121B allow: PUT, DELETE |
| /api/admin/systemconfigs/{id}（network/contract 同源） | 401 0B | 405 128B allow: DELETE, PUT | 405 127B allow: DELETE, PUT |
| PUT /api/admin/pending-rewards/{id}/mark-claimed | 401 0B | 404 134B BasicError | — |
| POST /api/admin/pending-rewards/payout-batches/{id}/cancel | 401 0B | 404 143B | — |
| POST /api/admin/pending-rewards/payout-batches/{id}/submit-tx | 401 0B | 404 146B | — |
| POST /api/admin/users/{address}/wealth-deposits/soft-delete | 401 0B | 404 180B | — |

405/404 body 均为 Jackson 序列化的错误对象，例：
`{"timestamp":"2026-11-12T06:12:08.068+08:00","status":404,"error":"Not Found","path":"/api/admin/pending-rewards/1/mark-claimed.html"}`
（405 同形，仅 error="Method Not Allowed"；path 原样保留后缀。）

## 判据
- 穿过 Spring Security 且 MVC 匹配到 handler → 405 + Allow（**这是 handler 存在性与方法集的最佳证据**）。
- 穿层但无 handler → BasicErrorController 404，path 原样。
- 获数据 → 200 或控制器业务 JSON（含 error/address/level/role/balance/txHash 等字段）。本批 20 发中为 0。

## 证伪条件
任一 200 / 任一业务 JSON / 任一 405 且 Allow 含 GET / 任一响应含角色或用户级字段 → 本阴性不成立。

## 复用提示
- 同站别再把「方法无关映射」当未测面：GET 轴已封闭。
- `.svg` 与 `.html` 完全等价，说明白名单后缀集合比已知更宽（`.ico/.png/.js` 可试，但同样只能穿层）。
- 剩余唯一价值：持合法 admin token 时 `.html/.svg` 变体是否绕过路径级审计/CSRF；无 token 时不值得再投入。