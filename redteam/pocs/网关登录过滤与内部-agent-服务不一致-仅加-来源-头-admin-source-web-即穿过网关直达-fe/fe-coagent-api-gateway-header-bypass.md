# 场景

Spring Cloud 网关 + 内部 agent 后端（Feign 互调）。
网关对管理端前缀有一条**全局登录过滤器**；内部服务则信任网关注入的头
（`exchange-token` / `admin-token`），并有一个「来源标记」头决定注哪一类。

# 核心判据：两层过滤不一致

1. **基线**（无附加头、无 token）：

   ```http
   POST /fe-coagent-api/index HTTP/2
   Host: <后端/管理端host>
   Content-Type: application/json

   {}
   ```
   ```json
   HTTP 200 {"code":"10002","msg":"用户未登陆","data":null,"succ":false}
   ```
   ← 网关的 JSON 信封。

2. **只加来源头**（仍然不带任何 token）：

   ```http
   POST /fe-coagent-api/index HTTP/2
   Host: <后端/管理端host>
   admin-source: web
   Content-Type: application/json

   {}
   ```
   ```json
   HTTP 500 {"timestamp":"…","path":"/fe-coagent-api/index","status":500,
             "error":"Internal Server Error","message":"value for name exchange-token == null"}
   ```
   错误体是**内部服务的 Spring 默认错误信封**，与网关信封完全不同
   → 请求已穿过网关登录过滤，直达后端。

3. **对照**：
   - `admin-source: admin`（无 token）→ `message` 变成 `value for name admin-token == null`
     → 该头被后端当作「以谁的身份」注入头的开关（admin-token 派生 exchange-token）。
   - `admin-source: web` + `admin-token: probe123` → 回到 `200 {"code":"10002"}` 
     → 绕过的是**网关层**，业务鉴权层仍在。

# 为什么算问题

- 鉴权纵深被砍掉一层：网关的登录过滤可被一个「来源标记」头整体旁路。
- 后端缺 token 时直接由 Feign 断言抛 500，回显内部头名 `exchange-token` / `admin-token`
  及派生关系 → 实现细节泄露。
- 一旦拿到任意有效 `exchange-token`，即可用同一头绕过网关直达管理接口 = 权限边界提升通道。

# 复现注意

- HTTP/2，请求间隔 ≥4 秒（CDN 会断连）。
- 前门（`www.<域名>`）不代理该前缀（404），必须打管理端/后端域名。
- 作用域仅 `/fe-coagent-api` 路由段：`/fe-ex-api` 等其它前缀加同一头仍 `10002`。
- `X-Forwarded-For: 127.0.0.1` 无效，别在这上面浪费轮次。
- 头名以目标前端 bundle 为准：在本族网关里它是「来源」语义、取值为 `web` / `admin`；
  若手头的名字被脱敏改写，去管理端 JS 里 grep 该前缀的请求封装拿到确切名字。

# 定级

**low**：未取得用户列表/角色/KV/导出等管理员数据（缺有效 token），
属鉴权层纵深失效 + 实现细节泄露；一旦配上有效 exchange-token 即升为后台接管。
