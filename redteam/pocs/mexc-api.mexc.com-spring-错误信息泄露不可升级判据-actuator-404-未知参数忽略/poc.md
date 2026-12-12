【判据与实测结果（api.mexc.com，2026-11-18）】
1) 泄露确认：GET /api/v3/avgPrice → 400，msg 含 "org.springframework.validation.BeanPropertyBindingResult" 与 "openAvgPriceRequest"；GET /api/v3/klines?startTime=abc → 400 含 openKlineQueryRequest + NumberFormatException。仅此，无堆栈/路径/SQL。
2) Actuator/文档面（全部 404 {"code":404,"msg":"Not Found"}）：
   /actuator /actuator/{health,info,env,mappings,beans,configprops,gateway/routes}
   /api/actuator /api/actuator/health /api/v3/actuator /v3/api-docs /swagger-ui/index.html /swagger-resources /error /api/error
   → kb#8532 的 env/heapdump 路线不适用。
3) mass assignment 判定：GET /api/v3/avgPrice?symbol=BTCUSDT&foo=bar → 200 {"mins":5,"price":"..."}；GET /api/v3/klines?...&zzz=1 → 200 正常 K 线。未知 query 参数被 Spring 静默忽略，无额外绑定字段可注入。
4) Spring4Shell(CVE-2022-22965) 前置：class.module.classLoader.* 及编码变体 class%2E / class%252E / Class. / class[module] → 全部 403 Akamai "Access Denied"（390–392B），请求未达后端；目标为嵌入式 Tomcat 单体 API，无 webapps 写 JSP 前提。
5) 结论：该类泄露在 mexc 上只作框架指纹与 DTO 字段类型探测，不产生权限/数据/会话；不要在其上投入爆破或注入预算。若同类系统另有 Actuator 暴露（参考 kb#8532）才值得升级。