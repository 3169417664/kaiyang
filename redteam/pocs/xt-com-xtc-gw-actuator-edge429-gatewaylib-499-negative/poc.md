## 结论（阴性/别再走）
xt.com 的 /xt-* 内部 Spring Cloud Gateway 面，SCG actuator 与 OpenAPI 两条收益路径在本目标均被双层防护封死，kb#7833（%61ctuator 绕 gateway-lib 防读过滤器）在本目标不具备可执行前提。

## 第 1 层：CloudFront 边缘（四 host 一致）
- 字面 actuator（大小写不敏感、含 /./ 段）：404 + 0 字节，server: CloudFront。
- 任意单/双百分号编码、任意路径位置：429 + 0 字节，server: CloudFront（--http1.1 同样 429）。
  - /%61ctuator、/a%63tuator、/%61ct%75ator、/%2561ctuator、/a%2563tuator、/%61ctuator%2Fhealth、/x/%61ctuator/health、网关根 /%61ctuator/health 全部 429。
  - 反证精确匹配：/%61tuator/health（解码=atuator）→ 正常 401，说明边缘是先解码再匹配 "actuator"。
⇒ 无法把 actuator 请求送到 origin。

## 第 2 层：origin 上 gateway-lib 敏感路径过滤器（code:499 "Illegal request."，HTTP200/79B）
- 命中前缀：/xt-report、/xt-report-stream、/rfapi、/xt-risk/public、/xt-message/public（/xt-app 只拦 admin）。
- 命中路径：/v3/api-docs、/v3/api-docs.yaml、/v3/api-docs/swagger-config、/v2/api-docs、/swagger-resources、/swagger-ui/index.html、/swagger-ui.html、/admin、/admin.html；/xt-report/public/api-docs 亦 499。
- 不命中（落后端/ token）：.git/config、druid、console、h2-console、index.html、swagger（非 swagger-ui）、health、metrics、info、env、prometheus、gateway/routes。
- 绕过全失败：%76%33/api-docs、v3/%61pi-docs、v3/api-doc%73、v3/API-DOCS、v3/api-docs/ 仍 499；v3/api-docs;.css、v3//api-docs、v3/api-docs%3f → HTTP400+499；%2f 组合 → Tomcat 400。
⇒ 过滤器单次解码后匹配且大小写不敏感，kb#7833 的编码/大小写/分号三种手法均无效。

## 附带观察
- 已注册前缀三态判别仍用 fact#10506 法：401 整前缀（/xt-report、/rfapi、/xt-report-stream）/ 后端404已 strip（/xt-user|xt-notice|xt-vip 的 public|private）/ 网关404 requestId+完整路径（/exchange-resource、/xt-lever、/xt-nft、/xt-pay、/xt-starter、/xt-member 全部未注册）。
- 无 503 "Unable to find instance" → 无服务名泄露；404 体无 trace/checkpoint → kb#8136 不适用。
- 对非 CloudFront 分发的 host（或日后边缘规则变化）可回捡：/xt-risk/public 是唯一“匿名可达 + 挂该过滤器”的组合。