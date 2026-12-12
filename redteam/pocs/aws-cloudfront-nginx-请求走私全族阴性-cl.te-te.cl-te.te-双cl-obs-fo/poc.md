# 结论
Amazon CloudFront（前置 nginx/Spring 源站）在 HTTP/1.1 与 h2→h1 两条路径上均为权威请求边界：TE 优先、边缘侧完成 chunked 解码并按 Content-Length 重编码给源站，严格校验 CL 文法，拒绝重复/冲突 CL 与 TE 变体，CL+TE 请求响应后关闭连接。因此 CL.TE / TE.CL / TE.TE / 双 CL / obs-fold / GET 携带体 / h2 降级 均不构成走私，也无法用于跨用户缓存投毒。

# 实测矩阵（2026-11-18, task#13）
| 变体 | CloudFront 结果 |
|---|---|
| CL=len + TE:chunked + body="0\r\n\r\n"+尾随请求 | 单响应；尾随 Host 伪造→403 CloudFront、Host=www→200 www 首页（边缘解析并路由） |
| CL + TE + 非法 chunk(ZZZ) | 400，Server: CloudFront（合法 chunk 时源站 nginx 500） |
| TE.CL（CL:4 + chunked 内层请求） | 单源站响应 |
| 双 CL 5/6 | 403 CloudFront |
| 双 CL 5/5 | 源站响应 + Connection: close，尾随不处理 |
| CL "5, 5" / "+5" / "5\t" / "0x5" / "5abc" / 空 | 400 CloudFront |
| CL "05" / "005" / "5 " | 接受，正常管线 |
| TE "chunked, identity" / "xchunked" / "\tchunked" | 501 CloudFront |
| TE "CHUNKED" | 接受 |
| TE chunked + cow（双头） | 400 CloudFront |
| "Transfer-Encoding : chunked"（冒号前空格） | 边缘容忍并解析，尾随仍为边缘管线请求 |
| obs-fold "Content-Length: 5\r\n 6" | 首响应源站 500，随后 400 CloudFront + close |
| GET + CL 体 | 403 CloudFront "Bad request." |
| HTTP/1.0 + TE:chunked | 源站 500/404 单响应 |
| h2 CL:0 但多发 DATA | 400 CloudFront |
| h2 CL:10 但少发 DATA | stream RST INTERNAL_ERROR |
| h2 双 CL | 400 CloudFront |
| h2 TE:chunked + 非 chunk 体 | 源站正常 500（证明重编码，未透传 TE） |
| 跨连接投毒（A 走私、B 正常） | 8/8 B 收到自己的响应，poisoned=0 |

# 附带观察
- CloudFront 按 Host 头路由，不校验 TLS SNI：单请求 SNI=fapi + Host=www.coinglass.com → 200 www 首页；Host 伪造 → 403。
- www 分布只允许 GET/HEAD，POST 一律 403 "distribution is not configured to allow the HTTP request method ... supports only cachable requests"。