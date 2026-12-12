# i13781 实测矩阵（2026-11-18，Vercel 边缘 www.coindesk.com）

通道：TLS 直连 76.76.21.61:443，SNI=www.coindesk.com，ALPN=http/1.1（Node tls 原始字节）。
第二请求固定 GET /robots.txt（基线 200/4802B/x-vercel-cache:HIT）。

| 用例 | 载荷 | 观测 | 判定 |
|---|---|---|---|
| 对照单发 | 1 GET | 1×200 | 计数有效 |
| 对照管线 | 2 GET | 2×200（x-vercel-id 后缀不同） | 计数有效 |
| CL.TE | CL=13+TE:chunked `0\r\n\r\nSMUGGLED`+GET | 404(/404) + 405(/robots.txt) | 边缘按 TE 重解析，残余当本连接新请求 |
| CL.TE 内嵌 | 0-chunk 后内嵌完整 GET /qa-smug-* | 404 + 404(8843B 内嵌页) + 200 | 内嵌请求仅作本连接管线请求 |
| 双 CL | CL:6 + CL:0 | 400（103B 边缘） | 拒绝 |
| TE 冒号前空格 | `Transfer-Encoding : chunked` | 400 invalid header name | 拒绝 |
| TE 重复/未知/引号 | xchunked / dup / "chunked" | 501 Not Implemented（121B 边缘） | 拒绝 |
| CL 不完整 | CL=100 仅 3B | 3.5s 无响应 | 阻塞等满，无提前分帧 |
| 前导 CRLF | 请求行前空行 | 400 | 拒绝 |
| H2 TE | TE:chunked+CL:5 / TE only | 405 应用（TE 被容忍） | 非 RFC 但未见影响 |
| H2 CL 不符 | CL=10/DATA=5 → 500；CL=5/DATA=10 → RST_STREAM | — | 边缘报错 |
| H2 走私 | POST+CL+TE，DATA=`0\r\n\r\n`+完整 GET /qa-h2inner-* | 外侧 404；独立新连接 robots=200、qa-h2inner=正常404 | 无跨连接污染 |

证伪条件：N 请求产生 N±1 响应；或独立连接收到对应内嵌标记路径的响应；或出现由嵌入体决定的外域 Location/Refresh 且缓存命中投递给另一连接。
附加：smuggling 形态 POST 触发 x-vercel-mitigated: challenge；Python/openssl h1 指纹被质询，Node/curl 可过。