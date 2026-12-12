复现：清空 http_proxy|https_proxy|all_proxy，python(pysocks) socks.socksocket() 以 SOCKS4 + rdns=False 直连 <edge_ip>:443，ssl 包装 SNI=ws.aivora.com、ALPN=http/1.1，直接 sendall 原始帧（curl 会重算/归一化，不可用），≥4.8s/枪。

必须配的同载体正控：GET /operations/api/app_kingkong/user/%73earch?query=zzq → 200/78B {"code":"10002","msg":"Not logged-in"}；GET /llmTrade/zzq<rand> → 500/0B。

形态与实测响应：
1) GET http://api.aivora.com/llmTrade/aiTraderJobHandler HTTP/1.1 + Host: ws.aivora.com + X-Forwarded-Host: api.aivora.com → 403/0B/sha1 da39a3ee/Server: CW
2) GET http://www.aivora.com/<同路径>（authority≠Host）→ 403/0B/da39a3ee，响应头集合不同（549B、Set-Cookie 无 Secure）=不同 POP/规则集但同结果
3) GET https://api.aivora.com/<同路径> → 403/0B/da39a3ee
4) GET \llmTrade\aiTraderJobHandler HTTP/1.1 → 400/154B/openresty
5) GET /llmTrade\aiTraderJobHandler HTTP/1.1 → 404/548B/sha1 65f3537c（nginx 默认 404 页）⇒ WAF 未匹配、origin 未归一
6) GET /llmTrade/aiTraderJobHandler#x → 403/0B
7) 两行 Host: ws.aivora.com / Host: www.aivora.com → 403/0B（按首个）
8) HTTP/1.0 无 Host（只 XFH: api）→ 403/348B/X-CCDN-FORBID-CODE: 040001/openresty
9) HTTP/0.9 裸请求 GET /path\r\n\r\n → 无状态行 403 HTML + Forbid_code 040001
10) GET\t/path HTTP/1.1（TAB 分隔）→ 400/154B/openresty
11) 单连接流水线：req1 正控 + req2 目标 → resp1 200/78B/10002，resp2 403/0B ⇒ WAF 逐请求检查

结论：请求行/Host/版本维同样无 bypass；唯一视图分叉（反斜杠穿 WAF）因 origin 不归一而死。回捡条件：上游换成会做 \→/ 归一的组件（IIS/ASP.NET、部分 Java 网关、带 merge 语义的反代）、CDN 规则从完整长路径改为前缀、出现源站直连或新 vhost。