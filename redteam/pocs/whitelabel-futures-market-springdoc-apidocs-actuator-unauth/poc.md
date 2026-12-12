# 白标 futures-market 微服务：springdoc + knife4j + actuator/health 匿名可读（第 3 台同构建实例）

> 同族条目：本模板已有 2 台已验证实例（48 paths / 71 schema / v3 66360B、66701B）。
> 本条目标 v3=66362B、v2=65098B，path/schema 数量完全一致 —— **同一份构建，只差 servers.url 与出口网络**。
> 因此这条记录的价值不是"新打法"，而是：① 第 3 台实例 → 可判定为白标产品级暴露，不是单站配置失误；
> ② 该构建公开命名空间里存在 user 级 settings 接口（IDOR 候选）；③ 前缀级阴性对照图。

## 1. 前置条件
- 目标 443 可达；出口能直连（记录代理亦可）。直连被防火墙丢包时换出口，**不要判成站点下线**。
- 零凭据：无账号 / Cookie / Authorization / APIKey / 签名头，只要浏览器 UA。
- 路径必须带微服务前缀：`/futures/fapi/market`（镜像 `/futures/dapi/market`）。漏前缀 → 404 或 SPA 外壳。

## 2. 请求与回显（原始记录）

### 2.1 OpenAPI 全量规范
```
GET /futures/fapi/market/v3/api-docs HTTP/2
Host: www.example-exchange.tld
User-Agent: <浏览器 UA>
Accept: */*
```
```
HTTP/2 200
content-type: application/json
66362 bytes   (同模板另两台 66360B / 66701B)

{"openapi":"3.0.3",
 "info":{"title":"Api Documentation", ...},
 "servers":[{"url":"https://www.example-exchange.tld:443"}],
 "paths": { /* 48 */ },
 "components": { "schemas": { /* 71 */ } },
 "securitySchemes": {}          <- 文档层面零鉴权方案
```

### 2.2 v2（Swagger 2.0）—— 同一服务另一出口
```
GET /futures/fapi/market/v2/api-docs HTTP/2
=> 200 application/json 65098B
   {"swagger":"2.0","host":"www.example-exchange.tld","basePath":"/futures/fapi/market","paths":{...48...}}
判据：v2.paths 集合 == v3.paths 集合（48/48）=> 合并为一条漏洞，不要算两条。
```

### 2.3 knife4j 调试 UI 与静态资源
```
GET /futures/fapi/market/doc.html                     => 200 text/html 1766B（knife4j-vue，引用 /webjars/js/app.<hash>.js）
GET /futures/fapi/market/webjars/js/app.<hash>.js     => 200 351940B
```

### 2.4 actuator
```
GET /futures/fapi/market/actuator/health
=> 200 application/vnd.spring-boot.actuator.v3+json
   {"status":"UP","groups":["liveness","readiness"]}

GET /futures/fapi/market/actuator/env   (及其它明细端点) => 400 空体
结论：仅 health 放行；不要再逐条刷 env/beans/mappings/prometheus。
```

### 2.5 镜像前缀
```
GET /futures/dapi/market/v3/api-docs => 200 / 66362B，与 fapi 逐字节一致
=> 同一服务两个挂载点，按一条记。
```

## 3. 阴性对照（本目标与同族另一台不同，值得记）
| 请求 | 回显 | 说明 |
|---|---|---|
| `/futures/fapi/market/v1/public/zzz` | 404，102B Spring JSON `{"status":404,"error":"Not Found","path":"/v1/public/zzz"}` | **不是 catch-all SPA**，证明 2.1 的 200 是真实文档 |
| `/pro/v3/api-docs` | 404 | 该前缀无服务 |
| `/uc/v3/api-docs` | 404 | 同上 |
| `/uc/p/v3/api-docs` | 403 `{"status":403,"error":"Forbidden","path":"/p/v3/api-docs"}` | 网关按前缀鉴权，但重写后路径变了 |
| `/futures/api/v3/api-docs` | 404 Next 外壳 125369B | 主站是 Next.js，说明"200 HTML"必须排除 |

> 与同族另一台实例的差异：那台随机路径回 200 SPA 外壳，本台回 404 Spring JSON ——
> 判据更干净，但也说明**不能跨实例套用"200 即 SPA"的经验**，必须逐台看 body 首字符与 content-type。

## 4. 判据表
| 结果 | 结论 |
|---|---|
| 200 + `application/json` + `json.loads` 成功 + `paths` 非空 | 泄露成立（落盘存证：status / size / sha256） |
| 200 但 body 为 HTML（`<div id="app">`、Next `__NEXT_DATA__`） | 网关兜底，假阳性 |
| 404 + 百字节 Spring JSON | 前缀或路径错；同时说明路由表是真实的（可作阳性佐证） |
| 403 | 该前缀开了鉴权；换 fapi/dapi/user/trade 对照，通常只有 market 开文档 |
| curl 000 / TLS reset | 出口问题，换出口重试 |
| v2 与 v3 都 200 且 paths 相同 | **同一条漏洞**，合并上报 |

## 5. 后续利用方向（只读优先）
1. 用 v3.json 的 `paths` + `components.schemas` 做精确参数构造，先跑零凭据只读 GET（行情、币种、合约参数在这套模板里本就公开，不算漏洞）。
2. 关注 public 命名空间里的 **user 级** 接口，例如：
   `/v1/public/event/reminder/settings/user/{userId}` —— 用户提醒/设置数据按 userId 取值。
   测试方式：用自己的账号 A 取 userId_A，再换 userId_B 只读一次；返回他人数据才算 IDOR。
   **未验证前不要写成漏洞**，也不要打任何写接口。
3. 若该台部署与同族"226 paths 含 /admin/*"的构建同源，再考虑 `%61dmin`、`%61ctuator` 这类单次编码绕过
   （必须 `curl --path-as-is`，否则客户端归一化造成假阴性）。本台 48 paths 未见 admin 面。

## 6. 资产侧结论
- 同一构建已在 3 个不同白标域名上复现（v3 66360/66362/66701 B，48 paths/71 schemas）→
  应作为**产品级/供应商级缺陷**推动修复（文档与 actuator 在网关前缀下走统一白名单），而不是按单站误配处理。
- 只影响接口地图与组件状态的可见性，不直接给出数据 → 定级 medium 合理；一旦配合 public 命名空间的 IDOR，可升级。