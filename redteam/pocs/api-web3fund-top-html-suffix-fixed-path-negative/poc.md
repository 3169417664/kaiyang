# .html 后缀旁路的边界：固定路径不成立（api.web3fund.top 实测）

## 结论
`/**/*.html` 的 Security permitAll 对**所有** .html 结尾 URI 放行，但 Spring Boot 3 的 PathPatternParser **没有 suffix pattern matching**，.html 不会被剥离。因此：

| 形态 | 结果 | 含义 |
|---|---|---|
| `GET /api/admin/users` | 401, 0B | Security 拦截 |
| `GET /api/admin/users.html?page=1&limit=5` | 404, 109B, `{"timestamp":...,"status":404,"error":"Not Found","path":"/api/admin/users.html"}` | 过了 Security，**无 handler** |
| `GET /api/admin/dashboard/stats.html` | 404, 119B, 同型（path 回显） | 同上 |
| `GET /api/admin/pending-rewards.html?page=1&limit=5` | 404, 119B, 同型 | 同上 |
| `GET /api/admin/pending-rewards/claim-jobs/1` | 401, 0B | Security 拦截 |
| `GET /api/admin/pending-rewards/claim-jobs/1.html` | 404, 25B, `{"error":"Job not found"}` | **控制器已执行**（末段 @PathVariable 吸收 .html） |
| `OPTIONS /api/admin/users/1.html` | 200, `allow: PUT,DELETE,OPTIONS` | 写路由未认证可达（未发 PUT/DELETE） |
| `OPTIONS /api/admin/users/1` | 401, 0B | 对照 |

## 复现
```bash
T=https://api.web3fund.top
curl -sS --noproxy '*' --path-as-is -m 20 -A "$ARTEX_UA" -w '\n[%{http_code} %{size_download}B]\n' "$T/api/admin/users"
curl -sS --noproxy '*' --path-as-is -m 20 -A "$ARTEX_UA" -w '\n[%{http_code} %{size_download}B]\n' "$T/api/admin/users.html?page=1&limit=5"
```

## 判别要点
- 看到 `{"timestamp","status":404,"error":"Not Found","path":"<原样 URI>"}` ⇒ 进了 MVC 但没命中 handler（说明后缀未被剥离）。
- 看到控制器自有业务 JSON（如 `{"error":"Batch not found"}`）⇒ 命中了 handler。
- 该目标所有 404 响应带 `content-disposition: inline;filename=f.txt`，可作识别特征。

## 升级条件
只存在一种真正可利用形态：admin GET 路由的末段为路径变量，且该变量不参与精确查询（仅日志/回显）、或在 parse 前被截断。固定路径与「变量参与精确查库」两种均判负，不必重复。