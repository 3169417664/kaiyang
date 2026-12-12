# Next.js `_next/data` + Cloudflare 缓存鉴权旁路

## 适用条件
- Next.js（pages router）站点，管理页/受保护页存在 `/_next/data/<buildId>/<route>.json` 数据路由；
- 前置 Cloudflare，缓存规则把 `/_next/data/*` 纳入缓存，但缓存键不含 `Authorization` / `Cookie`；
- 目标响应带 `cache-control: max-age=...` 且不是 `no-store`。

## 探测步骤
1) 从任意页面 HTML 取 `buildId`（`__NEXT_DATA__.buildId` 或 `/_next/static/<buildId>/_buildManifest.js`）。
2) 基线：匿名请求 `/_next/data/<buildId>/<protectedRoute>.json` → 期望 401/403、`cf-cache-status: BYPASS`。
3) 命中尝试：同 URL 末尾加空查询 `?`，观察是否变成 `200 + cf-cache-status: HIT`；再试裸 URL。
4) 证明缓存键缺陷：加 `Authorization: Basic d3Jvbmc6d3Jvbmc=` 与 `Cookie: a=1`，若仍 `HIT` 且 `etag`/body 与匿名一致 → 缓存键不含鉴权头。
5) 对照组：`?a=1`、`?_=1`、`?cb=123` 应 `BYPASS`，用于确认不是服务端放行。
6) 记录 `etag` 与 `age` 增长（同一 etag、age 递增 = 同一份缓存被反复消费）。

## 能做什么 / 不能做什么
- 能：匿名读取缓存中那一刻的受保护数据（部署 id、preview URL、inspectorUrl、SSR pageProps 等）。
- 不能：主动投毒。Cloudflare 默认不缓存带 `Authorization` 请求的响应；带着正确凭据请求得到 200 后，紧随其后的匿名请求仍然是 401。
- 不能：读取缓存之后的新数据（条目内容冻结）。
- 若缓存内容只是运维元数据，则无法升级为凭据/用户数据/RCE。

## 修复
- Cloudflare：`/_next/data/*` 与 `/api/*` 走 Bypass Cache，或配置正确 `Vary` 并禁止带 Authorization 的响应入缓存；purge 旧条目。
- 应用：管理类 SSR/API 返回 `Cache-Control: no-store`；发布/运维控制面移出公网主域并加 SSO/IP 白名单。