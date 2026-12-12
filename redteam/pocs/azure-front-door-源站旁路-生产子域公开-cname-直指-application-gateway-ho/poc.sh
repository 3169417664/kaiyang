brubank 实测（2026-11-10）：
- gestionclaves.brubank.com CNAME endpointeast → 52.254.111.198；app.brubank.com CNAME appgweast → 52.254.111.198；consent-east/consent-qa A=52.254.111.198；delivery/offerslanding CNAME 同源站。
- 直连响应无 x-azure-ref/x-cache，带 x-source: bb。
- endpoint1 经 FD /debug/pprof/ = 403:1484（FD WAF），直连源站 = 404:19（Go 后端未注册 pprof）→ WAF 绕过成立但无端点可打。
- 60 次连发 /graphql 两边均 60/60 200，无 429 → FD 对 GraphQL 无限流，旁路在限流维度无增益。
- 真正有影响的是「FD 上隐藏的应用」：consent 隐藏应用仅能经源站 Host 访问（见该任务的 unauthorized 类 finding）。
适用：Azure FD + 共享 AGW、多生产子域直指源站的场景。判据：响应头缺 x-azure-ref 且后端回显 x-source 类内部头。