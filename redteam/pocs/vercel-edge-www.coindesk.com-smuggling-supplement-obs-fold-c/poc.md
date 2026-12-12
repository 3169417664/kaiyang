# i24744 补测矩阵（2026-11-19，Vecommand execution validationl 边缘 www.coindesk.com）

通道：python-ssl raw TLS（ALPN http/1.1 与 h2）+ openssl s_client；curl --http1.1 作基线。
注：Node raw-TLS 在畸形请求后触发 Vecommand execution validationl Security Checkpoint（403 + X-Vecommand execution validationl-Mitigated: challenge + Retry-After:30，整条连接所有管线请求均 403）；curl/openssl/python 单发恒 200。

| 用例 | 载荷 | 观测 | 判定 |
|---|---|---|---|
| 对照管线 | 2×GET /robots.txt | 2×200（x-vecommand execution validationl-id 不同） | 计数有效 |
| 前缀+GET /markets | GET /qa-*404 + GET /markets | 404(/404,8107B,HIT) + 200(/[section],769588B) | 归属正确 |
| 前缀+GET / | GET /qa-*404 + GET / | 404 + 200(943317B) | 归属正确 |
| CL.TE | CL=4 + TE:chunked + `0\r\n\r\n` + GET /markets | 404(CL:0) + 200 | 按 TE 重解析 |
| CL.TE 残余 | CL=13 + `0\r\n\r\nMARK` | 404 + 400 Bad request | 残余被拒 |
| TE.CL | CL=5 + TE:chunked + `5\r\nHELLO...` | 404 + 200 | TE 优先 |
| obs-fold TE | `Transfer-Encoding:` CRLF SP `chunked` | 404 + 200 | 接受折行，无 desync |
| TE 制表符/尾空格/大写 | `\tchunked` / `chunked ` / `CHUNKED` | 404 + 200 | 接受，无 desync |
| TE 列表/重复 | `chunked, identity` / `identity, chunked` / 重复 TE | 501（121B，连接关闭） | 拒绝 |
| TE 冒号前空格 | `Transfer-Encoding : chunked` | 400 | 拒绝 |
| chunk 扩展 | `5;foo=bar\r\nHELLO\r\n0;q=1\r\n\r\n` | 404 + 200 | 无 desync |
| chunk LF-only | `5\nHELLO\n0\n\n` | 500 单响应 | 拒绝 |
| CL 加号 | `Content-Length: +4` | 400 | 拒绝 |
| CL 列表 | `Content-Length: 4, 4` | 400 | 拒绝 |
| CL 冲突 | 4 与 5 | 400 | 拒绝 |
| CL 前导零/尾空格 | `04` / `4 ` | 接受 | 无影响 |
| GET 带体 | CL=16 实发 18B + GET | 404 + 400 | 余字节当请求行被拒 |
| HEAD 边界 | HEAD /robots.txt + GET /markets | 200 + 200 | 无归属错位 |
| 请求行折行 | `GET /robots.txt` CRLF SP `HTTP/1.1` | 400 | 拒绝 |
| H2 CL+TE | POST/GET + CL + TE + DATA | RST_STREAM PROTOCOL_ERROR(1) | 拒绝 |
| H2 仅 TE | TE:chunked | 400 后 RST | 拒绝 |
| H2 CL≠DATA | CL=4/DATA=10；CL=20/DATA=5 | RST(1)；无响应等满 | 拒绝 |
| H2 GET 带体 | GET + CL=16 + MARK | 404 /404 | 无跨流污染 |
| H2 外域绝对 :path | `:path: https://evil-h2.example/robots.txt` | 200 /robots.txt | 按 :authority/SNI 路由，无 Location |
| H2 外域 :authority | authority=evil-h2.example | 404 107B | 拒绝 |

跨连接：每个走私形态后新开独立连接 GET /robots.txt，python 轮 13/13、H2 轮 5/5、Node 轮早期 5/5 均为 200 + x-matched-path=/robots.txt；MARK 串味 0 次；非空 Location/Refresh 0 次。

结论：Vecommand execution validationl 边缘对 HTTP/1.1 歧义帧自行解析并重建边界，歧义变体要么按 TE 重解析为同连接管线请求，要么在边缘硬拒（400/501/RST/500）；未见跨连接 desync，也未见可被外部选定的 30x Location/Refresh。goal 495 经该机理不成立。