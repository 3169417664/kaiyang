# 结论
Cloudflare 是权威请求边界：所有 CL/TE 歧义请求在边缘即被拒（400/501），不会以混合帧到达源站；h2 侧同样严格校验 CL/DATA 与 TE。唯一"被容忍"的畸形是 header 名冒号前空白（"Transfer-Encoding : chunked"/制表符/双空格），但边缘与 Next 源站一致按 CL 处理（把走私请求塞进 body 时只回 1 个响应、0 个第二响应），不构成 CL.TE。绝对形式 URI 的 authority 优先于 Host，跨 zone 一律 403。缓存键含 query，点段归一在边缘与源站一致，未发现跨 URL 内容错配。

# 实测矩阵（2026-11-19, task#14, defillama.com）
| 变体 | 结果 |
|---|---|
| CL=6 + TE:chunked + body("0\r\n\r\nG"+尾随GET) | 400 Cloudflare，nresp=1 |
| TE.CL（CL=4 + chunked 内层请求） | 400 Cloudflare |
| TE: xchunked / "chunked, identity" / 制表符 | 501 Cloudflare |
| TE: chunked + cow 双头 / 正常 TE+CL | 400 |
| 双 CL(5/6、5/5)、CL "5, 5"/"+5"/"0x5" | 400 |
| obs-fold CL / GET 带 CL body | 400 / 单 404（body 丢弃） |
| HTTP/1.0 + TE:chunked + 尾随请求 | 单响应 200 |
| "Transfer-Encoding : chunked"（冒号前空格，重放4次） | 被容忍并转发到 Next(404)，走私 body 只回 1 响应、vcal=0 → 两端一致按 CL |
| h2 CL≠DATA（多/少）、h2 TE:chunked、h2 双 CL | 400(155B Cloudflare) |
| h2 :path 绝对形式 http(s)://… | 400 |
| h2 TE: trailers | 正常 404 |
| 同连接流水线两请求 | 2 个正确对应响应，无错位 |
| 绝对形式 http://api.llama.fi/ + Host: defillama.com | 403（跨 zone） |
| 绝对形式 http://defillama.com/… + Host: 伪造 | 200，authority 优先、Host 被忽略 |
| 重复 Host | 取第一个（foreign first→403） |
| 任意不存在 *.zone Host | 530 error 1016（泛解析兜底，非接管） |
| CONNECT / OPTIONS * / TRACE | 400 / 400 / 405 |
| 缓存：同 URL 换 query 值 | MISS（query 在缓存键，不能投毒他人） |
| 缓存：/path/a/../b 与 /path/b 相同 query | HIT 同一条目且内容一致（两侧同样归一） |
| 静态兜底：.js/.css/.txt/.svg/.png/.woff2/.map | x-served-by: r2-fallback |
| .html/.json/.md/.xml | Next 源站 |
| 不存在 /_next/* | x-served-by: vercel-static-fallback (text/plain 9B) |
| HTML 页加 .css/.js 后缀 | 被 r2-fallback 404 拦截，无法缓存成静态扩展 |
| /api/* 加 .css 后缀 | 不被静态兜底拦截；calendar 路由仍 text/calendar，可被 CF 缓存（但 attachment，不可执行） |

# 判据（复用只需 3 条）
1) 决定性走私判据：CL=len(body)+TE 混淆，body=非法 chunk 或 "0\r\n\r\n"+尾随请求；若响应是 CF 自有 400/501 且 nresp=1/vcal=0，判否。只用"边缘容忍畸形头"+"收到 Next 404"不能判走私，必须看第二响应。
2) 绝对形式 URI：authority 与 Host 不一致时 authority 生效；跨 zone（另一 apex/CDN 主机）→403 即证明边缘按 zone 校验，不能导向非预期部署。
3) 缓存欺骗：同一路径换 query 值必须 MISS，才说明 query 在键内；点段归一变体若 HIT 且内容与 clean URL 一致，说明两侧归一一致，无跨 URL 错配。