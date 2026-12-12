# 网关影子路由零凭据暴露 knife4j 文档 UI

## 适用面
Spring Cloud Gateway（或同类网关）把某个路径首段当作服务名前缀，做 `StripPrefix=1` 转发到独立微服务；
网关只做路由不做鉴权；该微服务把 `knife4j` / `springfox` 依赖打在 classpath 上。
特征：`/<prefix>/doc.html` 返回 knife4j 的 SPA 外壳页；`/<prefix>/<不存在路径>` 返回 Spring Boot 原生错误体且 `path` 已剥掉前缀。

## 前置条件
- 无需任何账号 / token / Cookie / Authorization
- 出口能访问目标网关（Cloudflare 前置亦可）
- 必须先确认该前缀确实是「剥前缀转发到另一个应用」，否则可能是 SPA 兜底假阳性

## 步骤 0：三档 oracle 判型（最关键，别跳过）
```bash
# A) 目标前缀：应返回 Spring Boot 原生错误体，path 已剥前缀
curl -sk --noproxy '*' -H 'l: en' "https://<HOST>/<PREFIX>/__qa_probe__"
# → 404 / {"timestamp":"...","status":404,"error":"Not Found","path":"/__qa_probe__"}
#   ↑ path 里没有 /<PREFIX> ⇒ StripPrefix=1 转发成立

# B) 对照组：同网关的「主应用」域应返回业务包装体（形态完全不同）
curl -sk --noproxy '*' -H 'l: en' "https://<HOST>/zzz-nonexistent-<rand>"
# → 200 / {"code":500,"data":{},"message":"404 NOT_FOUND \"No static resource ...\""}
#   ↑ 明确不同 ⇒ 排除「统一兜底」造成的假阳性

# C) 根前缀不剥（旁证）
curl -sk --noproxy '*' -H 'l: en' "https://<HOST>/<PREFIX>"
# → 404 / {"timestamp":"...","path":"/<PREFIX>"}
```

## 步骤 1【核心】零凭据命中 knife4j UI
```bash
curl -sk --noproxy '*' -H 'l: en' -D - "https://<HOST>/<PREFIX>/doc.html"
```
成立判据（三条同时）：
1. `HTTP 200` + `Content-Type: text/html`
2. body ~1.9KB 的 SPA 外壳（`<!DOCTYPE html><html lang=en>...`）
3. body 含 `webjars/css/chunk-*.css` / `webjars/js/chunk-*.js` 的 prefetch 链（knife4j / springfox 前端资源）

## 步骤 2：数据源通常被边缘拦（如实记录边界）
```bash
curl -sk --noproxy '*' -H 'l: en' -D - "https://<HOST>/<PREFIX>/v2/api-docs"
# → 403 / Server: cloudflare / "Attention Required!"（CF 按 api-docs 关键字）
curl -sk --noproxy '*' -H 'l: en' -D - "https://<HOST>/<PREFIX>/swagger-resources"
# → 404 / Spring 原生错误体 path:"/swagger-resources"（穿透到后端，路由不存在）
```
⇒ 只证明「文档 UI 可达」，未拿到 API 描述 JSON 时**不要**声称泄露业务路径/参数/字段。

## 步骤 3：路由面横扫（确认业务路径不在此前缀直接可达）
```bash
for a in {a..z}; do
  curl -sk --noproxy '*' -o /dev/null -w "$a GET %{http_code} %{size_download}\n" \
    -H 'l: en' "https://<HOST>/<PREFIX>/$a"
done
# 每条 404 且 path 字段逐条回填 "/a".."/z" ⇒ 真实后端、非统一拦截层
```
再补服务名（user/account/wallet/fund/ledger/order/pay/payment/recharge/withdraw/deposit/settle/agent/admin/system/report/bill/trans/balance/amount）、
1..19 数字、二级前缀（api/internal/rpc/v1/v2/feign/service/inner）—— 全 404 即判「服务端业务路径不在此前缀下直接可达」。

## 影子路由属性判定（可选，需前端产物）
在客户端所有构建 / APK / CacheStorage 里 grep 该前缀：
- 若命中的全是前端 SPA 路由（如 `/dataCenter/*`），**不是** HTTP API 字面量；
- 带连字符的变体（如 `/data-center/request`）属于另一服务前缀；
- 无连字符的原前缀零字面量、零调用点 ⇒ 影子路由（未对外声明）。

## 失败时的常见原因
- `/doc.html` 返回 200 但是主站 SPA 页面（几万字节日志、`<div id="app">`）：这是 SPA 兜底，**不是** knife4j。必须用步骤 0 的 B 组对照排除。
- `/doc.html` 302 到登录页：网关该前缀有鉴权，本条不成立。
- `v2/api-docs` 403 但 `doc.html` 200：正常组合（CF 按关键字拦），影响面就是 UI 暴露。
- `swagger-resources` 也 200：可进一步拿 API 清单，提升影响定级。

## 影响与修复
- 影响：泄露「存在一个未在客户端声明的内部微服务前缀 + 其 classpath 装了 knife4j + 文档面无鉴权」；
  为后续针对该内部服务的路径/参数测绘降低成本（配合 kb#695 前缀枚举、kb#710 剥前缀判型）。
- 未直接泄露业务数据时为 low；若 `/v2/api-docs`、`/swagger-resources` 也通，按实际泄露内容上调。
- 修复：① 网关对该前缀补鉴权；② 生产移除 knife4j/springfox 或设 `knife4j.production=true`；
  ③ WAF 规则不要只维护 `api-docs` 单关键字（`doc.html`、`swagger-resources`、`openapi.json`、`v3/api-docs` 一并覆盖）；
  ④ 清理客户端零调用的影子路由前缀。