负面情报要点（均已实测）：
1) H1 走私：CL+TE / TE+CL → Fastify 404 + Connection: close，第二（走私）请求不回、连接被关；obfuscated TE（xchunked、chunked,identity、值前 tab、重复 TE、obs-fold）→ 400/501 awselb；仅 CL 前导零 "0004" 被接受（无安全影响）。
2) H2 走私：content-length 与 DATA 长度不符 → 400 awselb，无跨流污染；`transfer-encoding: chunked` 伪头不被拒但也不生效，DATA 内合并/拆分 "0\r\n\r\n"+走私请求均未执行（孤儿账号保持 ALIVE）。
3) 假停顿根因：`...Transfer-Encoding : chunked` 后直接接 body（缺头部终止空行）→ "0" 成为非法头行，ALB 静默不响应，精确 60s 后 EOF；去掉 TE 头同形状同样停顿；形式正确时 ALB 忽略该头并按 Content-Length 转发（0.5s 内 404）。
4) h2 vhost 混淆：:authority=A + host=internal → 200（Host 忽略）；:authority=internal + host=A → 403（按 :authority）；无 :authority 时按首个 Host 路由且同一 "-internal." 规则生效；重复 :authority/host 均取首值；userinfo、大小写、尾点、百分号编码、绝对 URI :path 均无路由错位（绝对 URI 400，百分号编码回落默认 nginx vhost）。