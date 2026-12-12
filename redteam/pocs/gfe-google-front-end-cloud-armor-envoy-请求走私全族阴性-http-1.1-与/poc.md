## 结论（negative）
GFE 前端正规化非常严格，未发现任一向量可在 GFE↔Envoy 之间制造 CL/TE 解析差异：
- 双 `Content-Length`（任意顺序）→ `HTTP/1.0 400 Bad Request`（54B Google 错误页），连接关闭。
- `Content-Length + Transfer-Encoding: chunked` → GFE 以 TE 为准、忽略 CL；0-chunk 之后的字节被 GFE 自己当作同连接下一条 pipelined 请求转发，会看到**两个响应**（这是前端解析，不是脱同步）。
- `TE.CL`（CL 只覆盖 chunk-size 行）与 `CL + TE: identity`（body = `0\r\n\r\nG`）→ Cloud Armor 403；但这些请求的 body 里都含请求语/`0\r\n\r\n`+尾随字节。控制组 `CL:4 + TE:chunked` + 无害 `4\r\nAAAA\r\n0\r\n\r\n` → 404 直过 ⇒ 403 是 **body 反走私特征**，不是框架统一拒绝。
- obs-fold `Transfer-Encoding:\r\n chunked` 被正规化为 chunked；`Transfer-Encoding : chunked`（冒号前空格）、`Transfer_Encoding`、双 TE、`CL: 0x6/+6/6, 6/-1/006` → 400/403。
- HTTP/1.0：不启用 chunked/keep-alive，单响应后关连接。
- HTTP/2→1.1 降级：`content-length` 与 DATA 长度不符（0/偏小/偏大）→ 一律 `400` + `RST_STREAM(PROTOCOL_ERROR=1)`；`:authority` 与 `host` 头不一致、`:path` 用 absolute-form（`http://host/path`）→ `RST_STREAM(1)`；`transfer-encoding: chunked` 被剥离；`connection:` 头被容忍。
- 路由差分：absolute-form 请求行的 authority 会覆盖 `Host` 决定 GFE 路由，但 Cloud Armor 仍按 URI path 判定，无绕过价值；`Host: <域>:80`（非 443 端口）→ Envoy 本地 `404 18B text/plain "fault filter abort"`，未触达上游。

## 复用检测法（可照抄）
1. 裸 TLS socket，`ctx.set_alpn_protocols(['http/1.1'])`（或 `['h2']` 配 python-h2），直连不走代理。
2. Oracle：smuggle 一条完整请求 `GET /__smug_<随机tag>`（或 POST+空体），`drain()` 收集首次响应后，再在同一连接发一条 `GET /__benign_<rand>`；若**任意**响应 body 出现 `__smug_<tag>`（Fastify 404 会回显路径、SPA 回 200 HTML）或首包内出现**两个响应**，说明前端自己做了 pipelining，需要与“后端脱同步”区分。
3. 真正的脱同步判据：被 smuggle 的请求要挂在**下一次请求之前**（follow-up 阶段才出现标记），而不是随第一次发送立即执行。
4. WAF 控制组：同一 CL+TE 框架，body 换成无害字符串仍 404/405 ⇒ WAF 只看 body 特征；被 403 ⇒ 框架/特征被拦。
5. H2：用 python `h2` 的 `H2Configuration(validate_outbound_headers=False, normalize_outbound_headers=False)` 才能发 `host` 与 `:authority` 不一致、absolute-form `:path`。

## 适用边界
适用于 Google Cloud 前端（`via: 1.1 google`）的站点；HTTP/3(QUIC) 降级未测（需 aioquic/nghttp3），如目标 Alt-Svc 暴露 h3 且持有相应客户端，可补测。