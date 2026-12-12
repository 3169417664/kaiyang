# 场景
自研交易所前端（Nuxt/Vue，token 存 localStorage['auth_token']）+ ASP.NET API。客服会话（helpdesk）消息由服务端做 HTML 实体编码存储，但前端 chunk 里 decodeHtml() 用 textarea.innerHTML 再解一次实体，随后 domProps:{innerHTML:e._s(e.formatMessageContent(n.body))} 注入 —— 实体编码被完全抵消。

# 判据（三步定生死）
1) 服务端存储态：GET /api/v1/helpdesk/history?id=<SessionId> 回读是否实体态（&lt;img …&gt;）。是 → 服务端这层是对的。
2) 前端 sink：在页面 chunk 里搜 `decodeHtml:function(html)` 是否出现 `createElement("textarea")` + `innerHTML` 二次赋值，以及 `domProps:{innerHTML:` 是否消费消息 body。
3) 真实执行：Playwright 直接打开生产页（不要用自建 HTML 复现），看 document.title 是否被改写 + console 是否出现唯一串；必须带阴性对照页（同上下文打开无关页面，零命中）。

# 关键坑
- 订单行 uid ≠ 18 位 orderId：helpdesk/c2corder 吃的是订单详情响应里的 data.uid；
- text 写入接口通常**有** SessionId 归属校验（本例 E 写 F 的会话 → 500 errcode 7，历史亦 errcode 302）：不要假设可跨用户投毒，先测；
- 载荷写入一次即长期留存，受害者每次开页重渲染 → 不必反复写（OPSEC 上也别反复写）；
- tokenHash 需按前端源码现算（例：h=((h<<5)-h+ord(c)) 取 32 位有符号），否则页面判定未登录、根本不发请求，会误判为 XSS 不执行；
- curl 遇平台 mitm 代理对该域 TLS 握手异常时，必须 `--noproxy '*' --resolve <api域>:443:<源站IP> -H "Host: <api域>"` 直连。

# 武器化方向
执行任意 JS 后：读 localStorage['auth_token'] + 伪造 auth_status_v1 → 外带（img/c fetch）；同时可调用全部 authenticated 接口。目标若为纯前端且无可写可执行目录，则停在这一步，不要硬找 webshell。

# 配套放大面
chat.<domain>/status 匿名泄露实时 HD 会话 ID；chat.<domain>/test 是完整 socket.io 调试控制台，填 chatId 即可订阅该会话 "m" 事件流。