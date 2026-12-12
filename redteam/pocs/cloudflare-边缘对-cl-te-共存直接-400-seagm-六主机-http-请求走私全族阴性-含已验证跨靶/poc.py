# 结论
seagm.com 六台 CF 前置主机（api/member/www/mini/openapi/pay）在可及路径上未观测到反代/源站解析差异。
# 矩阵（每形态 1~2 次，串行 ≥5s）
| 形态 | CF 回显 |
|---|---|
| CL.TE (CL=5+len(SMUG), "0\r\n\r\n"+GET) | 400 737B, n=1 |
| TE.CL (CL:4 + chunked, GPOST) | 400 737B |
| frame_consistent (CL:5 + chunked + "0\r\n\r\n") | 400 737B ← 关键：连帧自洽也拒 |
| TE: xchunked | 501 730B |
| TE: chunked + TE: x | 400 737B |
| TE: chunked + TE: identity | 400 737B |
| TE: "chunked, identity" | 501 730B |
| TE: identity + TE: chunked | 400 737B |
| transfer-encoding 小写 | 400 737B |
| 双 Content-Length 6/5 | 400 718B |
| GET + CL + TE + body | 400 737B |
| "Transfer-Encoding : chunked"（冒号前空格） | 透传为普通 POST，1 个状态行，无分裂 |
| h2 + TE:chunked / xchunked | 与基线逐字节相同（TE 被忽略） |
| h2 双 Content-Length | curl(92) HTTP/2 stream PROTOCOL_ERROR |
| h2 :path 内嵌 %0d%0a | 无响应头注入；路径归一化到 "/"，原始 path 被回显进 og:url（HTML 已编码） |
参考脚本：smuggle.py（H1 矩阵）、smuggle2.py（参考弹药形态 + keep-alive/TLS1.2）、h2test.sh（H2）。