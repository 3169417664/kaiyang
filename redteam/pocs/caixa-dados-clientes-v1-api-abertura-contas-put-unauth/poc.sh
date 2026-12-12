# 前置
- 目标为 /v1/api 形态的 Java/Spring 客户开户后端，前置 Azion
- 零账号；PUT 的 body 必须是合法 JSON 对象（空 body 被边缘 400 直接拦掉）
- 本机挂代理时 curl 必须 --noproxy '*'；DNS/SNI 不在边缘时 --resolve <HOST>:443:<EDGE_IP>

# 1) 核心判据：无 Authorization 的写请求到达应用层（自定义 error-id，不是 401/405）
curl -sk --noproxy '*' -D - -X PUT \
  -H 'Content-Type: application/json' \
  --data '{}' \
  "https://<HOST>/v1/api/abertura-contas/clientes"
判据：HTTP 500 + Content-Length ~74 +
{"details":"Error id <uuid>-245","stack":""}
→ 这是应用全局异常处理器签名，不是 WAF/CDN 通用错误页。

# 2) 证明该路径存在且只映射 PUT（GET 不被 token 门禁拦成 401）
curl -sk --noproxy '*' -D - "https://<HOST>/v1/api/abertura-contas/clientes"
判据：405 + Allow: OPTIONS, PUT + Content-Length: 0

# 3) 排除兜底/边缘：命名空间外 PUT 应 404
curl -sk --noproxy '*' -D - -X PUT -H 'Content-Type: application/json' \
  --data '{}' "https://<HOST>/v1/api/zzznotexist9f2"
判据：404 + Content-Length: 0

# 4) 对照：同一主机上存在严格校验 token 的端点
curl -sk --noproxy '*' -D - -X POST -H 'Content-Type: application/json' \
  -H 'Authorization: Bearer x' \
  --data '{"nuCpf":"<CPF_VALIDO>","nuTipoCanal":"18","dados":{"CEP":"01001000","TIPO":"A"}}' \
  "https://<HOST>/v1/api/localidades/endereco"
判据：401 + {"erro":"401","mensagem":"token inválido"}
→ 证明 500 不是统一门禁行为，而是 abertura-contas 写面没有被门禁覆盖。

# 同族写面（逐个替换最后一段做同样四步）
clientes | dados-cliente | contas | propostas | solicitacoes |
enderecos | cadastro | onboarding | endereco

# 附带佐证
- error-id 前半段 UUID 与同主机其他端点共享且末尾计数器连续（如 …-227…-236 → …-243…-260），
  说明写入试探确实落到同一个 JVM，而非不同边缘节点。
- 本次所有试探体（{}、{cpf:[]}、{cpf:123}、全字段占位）均为同构 500：无字段泄露、无 2xx、零写入。
  影响边界只能写到「无凭证请求可到达开户写业务代码」；要真正写入需正确的 DTO 契约。

# 失败时的常见原因
- PUT 返回 401/403 → 该环境写面已纳入门禁，本条不成立
- PUT 返回 400 → body 不是合法 JSON 对象（空体/纯文本被边缘拦）
- 返回 HTML 或固定长度拦截页 → 命中了边缘/WAF，不是应用层；检查 Host 与 --noproxy
- 命名空间外也返回 500 → 说明是兜底/网关行为，本条不成立（必须能拿到 404）