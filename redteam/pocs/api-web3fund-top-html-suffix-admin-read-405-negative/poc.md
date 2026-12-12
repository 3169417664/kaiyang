# 阴性：banners/announcements 的 {id}.html 未认证 GET = 405，读面不可读（api.web3fund.top）

## 实测矩阵（无 Cookie/Token，单发不重试，/api 间隔 12s，2026-11-12 11:09+08，task#198 intent#44438）

| # | 请求 | 结果 | Allow / 备注 |
|---|---|---|---|
| 1 | GET /api/admin/banners/1.html | 405，122B | `allow: PUT, DELETE`；BasicError `{"status":405,"error":"Method Not Allowed","path":"/api/admin/banners/1.html"}` |
| 2 | OPTIONS /api/admin/banners/1.html | 200，0B | `allow: PUT,DELETE,OPTIONS` |
| 3 | GET /api/admin/banners/1（基线） | 401，0B | Spring Security 统一 deny |
| 4 | GET /api/admin/announcements/1.html | 405，128B | `allow: PUT, DELETE`；path 原样回显 |
| 5 | OPTIONS /api/admin/announcements/1.html | 200，0B | `allow: PUT,DELETE,OPTIONS` |
| 6 | GET /api/admin/announcements/1（基线） | 401，0B | — |

## 判读（与写面阴性情报的差异点）

- `.html` 形态确被 Spring Security 的 `/**/*.html permitAll` 放行到了 MVC（401→405），但该 handler **只声明了 PUT/DELETE**，GET 在方法匹配阶段即被拒 → 405。
- 因此**不要**把 banners/announcements 的 GET 结果归因为「@PathVariable 数值转换失败（400）」：转换根本没执行。该 400 只出现在 PUT/DELETE 分支（见 negative 条目 api-web3fund-top-html-suffix-admin-write-negative）。
- 无 2xx、无列表/管理语义 ⇒ 不存在未认证读取横幅/公告管理数据的路径；也无需再补 withdraws/users 对账。

## 不要做什么

- 不要再对这两族的 `.html` 形态发 GET/OPTIONS 试探；不要为「验证读面」再打 withdraws/users。
- 后续若拿到 admin JWT 或 adminWallet 私钥，`.html` 形态的 PUT/DELETE 是**免 Cookie 的写通道**（handler 确在鉴权白名单内），届时可直接沿用该路径（写语义此前已证否：400/不落库）。