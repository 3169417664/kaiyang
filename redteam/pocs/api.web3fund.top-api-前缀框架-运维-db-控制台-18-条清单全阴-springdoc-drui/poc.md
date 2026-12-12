路径清单（全部只读 GET，勿重试）：
401 len0 = Security deny：
/api/v3/api-docs
/api/v3/api-docs/swagger-config
/api/h2-console/
/api/h2-console/login.jsp
/api/druid/sql.json
/api/druid/websession.json
/api/error
/api/info
/api/health
/api/metrics
/api/beans
/api/mappings
/api/env
/api/configprops
BasicError 404（穿 MVC，仅回显 path，非产品资源）：
/api/swagger-ui/index.html (114B)
/api/webjars/swagger-ui/index.html (122B)
/api/druid/index.html (109B)
nginx 本地 404 HTML（138B，未进后端）：
/api/swagger-ui/swagger-initializer.js
基线：/api/config/system→200/942B product JSON；/api/zzq9k1m→401/0；/api/zzq9k1m.html→404/105B BasicError。