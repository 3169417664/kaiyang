# Spring Cloud Gateway 默认错误页堆栈泄露（复现手册）

## 前置条件
- 目标是 Spring Cloud Gateway（底层 Spring WebFlux + Reactor Netty），且错误响应由 Spring Boot
  `DefaultErrorAttributes` 生成。
- `server.error.include-stacktrace` 未设为 `never`（默认 `on_param`、运维常写成 `always`），
  且未注册自定义 `ErrorWebExceptionHandler`。
- 无需任何 Cookie / Token / 会话，匿名可达。

## 请求（实测原始报文）
```
GET /actuator HTTP/1.1
Host: <GATEWAY_HOST>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36
Accept: */*
Connection: close
```
curl 等价（Windows 执行机，绕本机代理 + DoH 绑真实 IP）：
```
curl.exe -s -k --noproxy "*" --resolve <GATEWAY_HOST>:443:<REAL_IP> \
  -H "Accept: */*" -o out.json -D hdr.txt \
  "https://<GATEWAY_HOST>/actuator"
```

## 命中响应（节选）
```
HTTP/1.1 404 Not Found
Content-Type: application/json
Content-Length: 7632

{"timestamp":"2026-11-04T22:51:18.208+00:00","path":"/actuator","status":404,
 "error":"Not Found",
 "trace":"org.springframework.web.server.ResponseStatusException: 404 NOT_FOUND\n\tat
   org.springframework.web.reactive.resource.ResourceWebHandler.lambda$handle$1(ResourceWebHandler.java:408)
   ...\n\tat reactor.netty. ...\n
   Error has been observed at the following site(s):\n
   \t*__checkpoint ⇢ org.springframework.cloud.gateway.filter.WeightCalculatorWebFilter ...\n
   \t*__checkpoint ⇢ org.springframework.boot.actuate.metrics.web.reactive.server.MetricsWebFilter ...\n
   \tOriginal Stack Trace:\n ... \n
   HTTP GET \"/actuator\" [ExceptionHandlingWebHandler]",
 "requestId":"57a43185-6057"}
```

## 判据
1. 404 + `Content-Type: application/json`（不是网关/SPA 自建 HTML 页）；
2. `Content-Length` 远大于正常错误页（实测 7632B，普通 404 JSON 约 100~200B）；
3. 存在 `"trace":"` 且含 `\tat org.springframework.` / `\tat reactor.netty.`；
4. 存在 `*__checkpoint ⇢` 与 `[ExceptionHandlingWebHandler]`（WebFlux 上下文传播链特有）；
5. 附带 `requestId`。

## 价值与边界
- 泄露：框架与组件代际（`ResourceWebHandler.java:408` 行号可对版本区间）、网关内部过滤器链
  （`WeightCalculatorWebFilter`、`MetricsWebFilter`）、`ExceptionHandlingWebHandler`、Netty 栈。
- 不泄露：任何用户数据、配置值、凭据、绝对路径以外的业务信息。
- 定位：info-leak / low，属于"选型情报"，本身不构成利用链；不要把它写成 RCE。
- `/actuator` 返回 404 只说明该路径未路由，**不等于** actuator 未启用；actuator 端点通常
  挂在 `management.server.port` 或 `/actuator/**` 被网关过滤，需另探管理端口。

## 同类横向
同一网关家族的其他子域/vhost 逐个打同一随机不存在路径；同款框架通常形态一致，命中一次后
其余按"同型线索"记录，不重复取样。

## 失败原因排查
- 返回 HTML 404 / 200 SPA 兜底 → 自定义错误处理或前端接管，trace 不出现；
- 404 JSON 只有 `timestamp/path/status/error` → `include-stacktrace=never`，判死；
- 403/502/超时 → 前置 WAF/CDN 拦截，换 `--resolve` 直连源站再试；
- 只有 `/actuator` 特殊 → 该路径命中业务兜底，换随机路径复测。