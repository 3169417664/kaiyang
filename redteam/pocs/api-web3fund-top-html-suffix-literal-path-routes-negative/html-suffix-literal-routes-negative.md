# api.web3fund.top：.html 后缀绕过对「字面量路径」admin 路由无效（阴性）

## 结论
`/**/*.html` permitAll 只能让请求通过 Spring Security；能否到 handler 仍取决于 MVC 路由匹配。`.html` 不会被 suffix pattern matching 剥离，而是原样成为 URI 的一部分：
- 末段是 `@PathVariable` 的路由（`/api/admin/users/{address}`、`/api/admin/pending-rewards/payout-batches/{id}`）→ 变量值变成 `xxx.html`，handler 命中（回业务错误或 405 + Allow）。
- 末段是固定字面量的路由 → 无 handler，回 BasicErrorController 404。

## 实测矩阵（2026-11-11T23:50 UTC+8，intent#42530，31 发）
前置：`curl -sS --noproxy '*' --path-as-is -m 20 -A "<浏览器UA>"`，无 Cookie/Authorization，写路由 body 一律结构性无效（`{}` 或零 part multipart）。

| 路由 | 纯形态 | +.html | OPTIONS +.html |
|---|---|---|---|
| POST /api/admin/upload | 401 0B | 404 110B BasicError | 404 110B |
| POST /api/admin/issue-rewards | 401 0B | 404 117B | 404 117B |
| POST /api/admin/wealth-deposits/manual | 401 0B | 404 126B | 404 126B |
| POST /api/admin/release-wealth-meaa | 401 0B | 404 123B | 404 123B |
| POST /api/admin/settle-wealth-rewards | 401 0B | 404 125B | 404 125B |
| POST /api/admin/reconciliation/mark-status | 401 0B | 404 130B | 404 130B |
| POST /api/admin/pending-rewards/payout-batches | 401 0B | 404 134B | 404 134B |
| POST /api/admin/pending-rewards/batch-mark-claimed-async | 401 0B | 404 144B | 404 144B |
| GET /api/admin/withdraws?page=1&limit=5 | 401 0B | 404 113B | 404 113B |

404 body 统一为 `{"timestamp":..,"status":404,"error":"Not Found","path":"<原样 URI>"}`，长度随 path 线性增长 = 通用错误页，不是控制器业务 JSON。

对照（同批实测）：
- `/api/admin/users/0x2679c01ecffdadc9e9561d70a909e633af752621` → 401 0B；同路径 `.html` → **405，allow: PUT, DELETE**（末段变量路由可穿透，未执行写）。
- `/api/zzz` → 401 0B；`/api/zzz.html` → 404 101B BasicError（白名单作用于全 `/api/**`）。

## 判据
穿透 = 400 含业务文案 / 405 带 Allow / 500 / 2xx / OPTIONS 200+Allow。回落 BasicError 404（且 path 原样含 `.html`）= 未触达 handler，该路由收口。

## 证伪条件
任一上述路由的 `.html` 出现业务 400/500/2xx 或 405+Allow，或 OPTIONS 返回 200/405+Allow → 本阴性结论被推翻。
