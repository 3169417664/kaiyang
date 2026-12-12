实战样例（nice.panewslab.com，Nuxt CMS，CF 前置）：
- SSR 200 页（/quick-navigation、/、/permissions/roles、/event-calendar/events、/?x=1.css、/quick-navigation%3F.css）：正文内嵌请求者 universal-session-id（形如 https://signal.panewslab.com/ssologin?token=<USID>），响应带 Set-Cookie: dashboard-sidebar-default，无 Cache-Control、无 cf-cache-status；请求已带 dashboard-sidebar-default 时 Set-Cookie 消失，但仍不缓存。
- 404 Nuxt 错误页（/quick-navigation.css、/quick-navigation/x.css、/sitemap.xml、/zz*）：正文同样内嵌 id、不带 Set-Cookie，但 cache-control: private,no-cache（HTML）/no-cache（JSON 404），无 cf-cache-status。
- /.generated/static/* 真实 .js：public,max-age=31536000,immutable + cf-cache-status: HIT（带目标 cookie 也 HIT → 无 bypass-on-cookie）。
- 10s 延迟无 Cookie 复请仍 302 → 无异步 cache fill。
- Origin 遍历（www/apex/子域/evil/null）：ACAO 始终字面 `*`、ACAC:true、无 Vary: Origin → 凭据模式被浏览器拒绝；无凭据则 302 不含 id。
结论：无 Cache Rule 时，CF 默认不缓存 text/html（即使 URL 以 .css 结尾），缓存欺骗轴应判死；若未来开启 Cache Everything/Ignore cache-control/Edge TTL，最短泄露路由是“含 id 且无 Set-Cookie 的 404 错误页”与 /path%3F.css 形态 URL。注意 404 的 Vary: accept, sec-fetch-mode 不被 CF 尊重（CF 只认 Accept-Encoding），届时存在跨模式缓存投毒隐患。