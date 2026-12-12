## 问题

Cloudflare Pages 项目常带自研 404/fallback 页（例如「页面跳转中…」：按 `location.pathname` 第一段拼 base 后 `location.replace` 回首页）。这类页面：
- 返回 404，但 **body 有真实 HTML 内容与 1395B 级别长度**，容易被误读成"路径存在但需要跳转"；
- 全站未知路径 **同一个 md5**，看起来像"WAF 拦截层"；
- 带 `access-control-allow-origin: *` + `cache-control: no-store`，看起来像应用响应。

## 判据（必须做阳性对照）

1. **同一宿主、同一目录**打一张确定存在的静态文件：
   `GET /assets/img/<hash>.png` → 200 + `image/png` + 文件头 `\x89PNG`
   → 证明目录真实可读、文件存在即 200。
2. 此时 `/assets/*.js`、`/assets/*.js.map` 的 404 才是「文件确实不存在」，而不是"统一兜底页假阴性"。
3. 反向陷阱：如果阳性对照也 404 同 md5 → 说明 fallback 吃掉了一切，探针零信息量，需要换真实存在的入口（首页 HTML 里 `src=` 引用的资源）。
4. sourcemap 泄露判据只有一条：`200` 且 body 以 `{"version":3` 开头，且含 `"sources":[...]`。body 是 HTML 一律不算。

## 顺带记坑

- `GET /item/72.html` 返回 **308 + location: /item/72**（剥 .html 后缀）是 Cloudflare Pages 的 clean-URL 规则，**不是**"文件存在"的信号；跟一次 `/item/72` 才是真结论。
- CF 错误页与 Pages 兜底页/源站 nginx 404 三者要分开记：CF 错误页 body 是 `error code: 5xx`（16B）；源站 nginx 404 是 548B `<center>nginx</center>`；Pages 兜底是项目自研 HTML。
- 自定义域与 `<project>.pages.dev` 可能解析到不同 CF 段（自定义域走普通 anycast，pages.dev 走 188.114.x 或 2a06:98c1:312x:: Pages 段），**"pages.dev 直连可绕过自定义域 CF 规则"这一假设不成立**——实测两入口返回逐字节相同内容，规则在同一项目上生效。