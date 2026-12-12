# 前置
- 目标为 Spring Boot 后端应用，挂在 CDN/Azion 边缘之后（开发/测试环境子域常形如 <random>-<app>.<org>）
- 零账号 / 零 Cookie / 零 Authorization
- 本机挂代理或 fake-ip 时必须 curl --noproxy '*'；HTTP/2 偶发 framing error 时加 --http1.1；
  DNS 不指向边缘时用 --resolve <HOST>:443:<EDGE_IP> 钉住边缘

# 1) 一击定性：匿名读版本元数据
curl -sk --noproxy '*' --http1.1 -D - \
  --resolve <HOST>:443:<EDGE_IP> \
  "https://<HOST>/sinbc-api/v1/versao"
判据：200 + application/json，body 形如
{"servidor":"sinbcpj-lx0052","commit":"a4474147066e8bb9eed34e01025f3a3f8da52bff","versao":"2.25.0.2","build":"1907"}
出现 servidor（内部主机名）、commit 全哈希、versao、build 即成立。statics 字段可能残留 ${statics} 占位符。

# 2) 确认 Spring Boot 直连、错误面泄露框架类名
curl -sk --noproxy '*' --http1.1 "https://<HOST>/sinbc-api/"
判据：405 + {"status":405,"exception":"org.springframework.web.HttpRequestMethodNotSupportedException","path":"/sinbc-api/"}

# 3) 该 nb 路径不在会话过滤器内（应用层 500 + 内部节点名）
curl -sk --noproxy '*' --http1.1 -D - "https://<HOST>/sinbc/nb/session/validar"
判据：500 + {"mensagem":"Falha ao validar sessao usuario."}
      且 Set-Cookie: JSESSIONID="...nodelx0052:sinbcpj-lx0052"（内部节点名）

# 4) 边界对照：业务数据端点仍受统一 session 过滤器保护
curl -sk --noproxy '*' --http1.1 -D - "https://<HOST>/sinbc-gerenciador-pj/nb/listarContas"
判据：401 + 响应头 sessionTimeOut: true +
{"message":"Sua tempo de sessao esgotado por inatividade.","erro":"Tempo de sessao esgotado"}
→ 影响范围以元数据/内部标识泄露为限，不要据此声称可读业务数据。

# 失败时的常见原因
- HTTP/2 framing error / 连接重置 → 加 --http1.1 重试
- 拿到 CDN 兜底页或假 200 → 忘了 --noproxy '*'
- 200 但 body 不是 JSON → 命中了边缘缓存/错误页，检查 Host/SNI 与 --resolve
- /sinbc-api/v1/versao 返回 401/404 → 该环境已把元数据端点纳入门禁，结论不成立（换路径/换环境再试）