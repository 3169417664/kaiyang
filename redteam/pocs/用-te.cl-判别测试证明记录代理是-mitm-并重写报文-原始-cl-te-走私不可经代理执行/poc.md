# 判别脚本要点（Python，经 HTTPS_PROXY CONNECT 后裸 TLS）
- CONNECT 后用 ssl.wrap_socket(verify_mode=CERT_NONE, server_hostname=目标域名)
- TE.CL 请求：headers 同时带 Content-Length: 4 与 Transfer-Encoding: chunked；body = hex(len(inner))+"\r\n"+inner+"\r\n0\r\n\r\n"
- inner = "GET /<被门/WAF拦的字面> HTTP/1.1\r\nHost: <host>\r\n\r\n"
- 读取到 10s 无新字节为止，落盘原始字节，统计 b"HTTP/1.1" 出现次数与内层目标是否出现在响应里
- 实测矩阵（boying1）：B1 preInfo 1 响应 200/6000；T1 CL.TE 2 响应(200+403/118)；T2 TE.CL 1 响应(200/6000)；T7 管道化 2 响应