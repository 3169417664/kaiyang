# 负面情报：BitradeX 备用网关域的【裸根】/actuator 只暴露 health，深端点未注册（不是被过滤）

## 结论
app.bitradex.com、app.bitradex-test.com 匿名 GET /actuator/health 返回 200（泄露 podName/podIp/hostIp/nodeName/labels、Kafka topicsInUse、MySQL/Redis cluster 形态），但**同域裸根 /actuator 的其它所有管理端点都不存在**：管理端点索引 `GET /actuator` 的 `_links` 只有 `self / health / health-path` 三项，即 `management.endpoints.web.exposure.include` 只含 health。因此 env/configprops/heapdump/mappings/gateway/routes 走不通，**拿不到 access-token.secret，也不可能靠自签 HS256 admin JWT 过 499 门**。

## 判据（一眼判死，别再试变体）
```bash
curl -sk --noproxy '*' -H 'check_agent: app_traffic' https://app.bitradex.com/actuator
# 200 {"_links":{"self":{"href":"https://app.bitradex.com:80/actuator"},"health":{...},"health-path":{"href":".../actuator/health/{*path}","templated":true}}}
```
`_links` 只有 health → 该实例所有深端点都没注册，换编码/换 token 无意义。

## 404 与 499 的区分（别混判）
- 裸根 /actuator/env → HTTP 404 + gateway-app 自身 Spring 错误体：
  `{"timestamp":"...","path":"/actuator/env","status":404,"error":"Not Found","message":null,"requestId":"..."}` ← 请求已进应用、路由未注册。
- /v1/<svc>/actuator/env → HTTP 200 + `{"code":499,"msg":"Illegal request."}` ← 网关门拦。
两者是完全不同的失败原因，404 不能记成"被 WAF 拦"。

## 已实测阴性矩阵（2026-11-13，全部 404）
- 匿名 14 路径 × 2 域：env、configprops、heapdump、heapexport、mappings、gateway/routes、loggers、beans、threaddump、jolokia、metrics、prometheus、scheduledtasks、info
- 32 变体 × 2 域：env/、env;x=1、env.json、%65nv、/%61ctuator/env、/%61ctuator/%65nv、/%61ctuator/gateway/routes、gateway/%72outes、/actuator/./env、/actuator//env、//actuator/env、/Actuator/env、/ACTUATOR/ENV、根路径 /env /configprops /mappings /gateway/routes /heapdump /loggers、/manage/env、/management/env、/actuator/health/../env、env%3b、env%2f..%2fenv
- 带 uid 68562378806 的 RS256 用户 token（exp 2026-12-08，全套 App 头）复打 12 条：结果与匿名完全一致，token 不改变暴露面
- 唯二 200 的附加路径：/actuator（索引）、/actuator/health/liveness（53B）、/actuator/health/readiness（1634B，组件集同 health）

## health 里能拿到的（有情报价值，但仅限本 pod）
prod：podName gateway-app-75b795ccb4-8hnf8 / podIp 10.18.134.59 / hostIp 10.18.139.201 / node ip-10-18-139-201.ap-northeast-1.compute.internal，labels 含 sidecar.bitradex.com/{cpf.agent,enabled,jmx.agent,otel.agent}.enabled
test：gateway-app-5cbbb8587b-9bg2w / 10.9.137.86 / 10.9.134.187（与 X-Upstream-Addr: 10.9.137.86:8080 吻合）
Kafka topics：API_STATISTICS、USER_IP_PARSE、USER_TOKEN_INVALID_BEFORE、RISK_OBJ_DISALLOWED_BEHAVIOR；db=MySQL；redis cluster_size=3。

## 待办
app.richx.net / app.bitradexapp.com 未打（scope 审批中）；审批后仅需一发 GET /actuator 看 _links 即可判定，不要重复 32 变体。