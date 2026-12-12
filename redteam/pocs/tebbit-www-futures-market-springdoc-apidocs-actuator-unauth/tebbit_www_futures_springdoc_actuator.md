# www.tebbit.com：futures-market 微服务 springdoc + knife4j + actuator/health 匿名可读

> 同族条目（同一白标模板，推荐先读）：
> - KB 891 `aeget-futures-springdoc-apidocs-actuator-health-unauth`（aeget.com，48 paths，附可复用 bash 脚本）
> - KB 1654 `hashex-net-futures-market-springdoc-apidocs-admin-226-unauth`（hashex.net，226 paths，含 `%61dmin` 编码绕过）
> - KB 7886 `teb-linkdevnetwork-futures-market-springdoc-apidocs-actuator`（Tebbit 白标 teb.linkdevnetwork.com，48 paths）
> - KB 23339 `whitelabel-futures-market-springdoc-apidocs-actuator-unauth`（astx.io，48 paths/71 schemas，判据表最全）
>
> **本条定位**：同一模板在正式主站 `www.tebbit.com` 上的实例，且**构建不同**
> —— 本台 v3=60448B / 44 paths / 68 schemas，同族其它实例是 48 paths / 71 schemas / 66000+B。
> 因此不能套用别台的 paths 清单，必须以本台拉到的为准。

## 1. 前置条件
- 目标 443 可达，出口能直连。本机首次 TLS `unexpected eof` 属出口网络问题，
  重试或换直连出口即可，**不要判成站点下线**。
- 零凭据：无账号 / Cookie / Authorization / APIKey / 签名头，只要常规浏览器 UA。
- 路径必须带微服务前缀：`/futures/dapi/market`（镜像 `/futures/fapi/market`）。漏前缀 → 404 或 SPA 外壳。

## 2. 请求与回显

### 2.1 OpenAPI 3 全量规范（一条请求定性）
```
GET /futures/dapi/market/v3/api-docs HTTP/2
Host: <TARGET>
User-Agent: <浏览器 UA>
Accept: */*
```
```
HTTP/2 200
content-type: application/json
60448 bytes
{
  "openapi": "3.0.3",
  "servers": [{"url": "http://<TARGET>:80"}],
  "paths": { /* 44 条 */ },
  "components": { "schemas": { /* 68 个 DTO */ } },
  "securitySchemes": {}
}
```
`securitySchemes` 为空 → 文档层面零鉴权方案；`components.schemas` 给出全部请求/响应 DTO 字段名与类型，
是后续参数精确构造、越权/IDOR 试探的现成模板。

### 2.2 v2（Swagger 2.0）—— 同一服务另一出口
```
GET /futures/dapi/market/v2/api-docs HTTP/2   => 200 application/json 59568B
{"swagger":"2.0","basePath":"/futures/dapi/market","paths":{ /* 44 条 */ }}
```
判据：`set(v2.paths) == set(v3.paths)`（本台 44/44）→ **同一服务两个文档出口，合并为一条漏洞**，不要算两条。

### 2.3 knife4j 在线调试 UI 匿名可达
```
GET /futures/dapi/market/doc.html
=> 200 text/html 1766B（knife4j-vue，引用 /webjars/js/app.<hash>.js）
```
可直接在浏览器里对文档内接口发请求（带业务鉴权头的接口仍会被拒，但界面本身无需登录）。

### 2.4 actuator/health
```
GET /futures/dapi/market/actuator/health
=> 200 application/vnd.spring-boot.actuator.v3+json 49B
   {"status":"UP","groups":["liveness","readiness"]}
```
明细端点（`env` / `beans` / `mappings` / `prometheus`）一律 **400 空体** → 仅 health 放行，
影响面就是"服务存活 + 存在"，别再逐条刷。

### 2.5 镜像前缀
`/futures/fapi/market/v3/api-docs` 与 dapi 内容一致 → 同一服务两个挂载点，按一条记。

## 3. 阴性对照（本类漏洞防假阳性的关键）
| 请求 | 回显 | 结论 |
|---|---|---|
| `GET /zzq-not-exist-9137abc.html` | 200 / 7299B / text/html | **主站确有 SPA catch-all**，所以"200 HTML"不能当证据 |
| `GET /futures/dapi/market/v1/public/zzz` | 404 / 102B / application/json `{"status":404,"error":"Not Found","path":"/v1/public/zzz"}` | 服务前缀下是**真实 Spring 路由**，证明 2.1 的 JSON 来自微服务而非前端兜底 |
| `GET /futures/{trade,user}/.../v3/api-docs`、同前缀 `actuator/health` | 403 | 网关按前缀鉴权，本模板通常只有 market 开文档 |

## 4. 判据表
| 结果 | 结论 |
|---|---|
| 200 + `application/json` + `json.loads` 成功 + `paths` 非空 + `securitySchemes={}` | 泄露成立（落盘：status / size / sha256） |
| 200 但 body 是 HTML（`<div id="app">`、`__NEXT_DATA__`） | 网关 SPA 兜底，**假阳性** |
| 404 + 百字节 Spring JSON | 前缀/路径写错；同时说明路由表真实，可作阳性佐证 |
| 403 / 0B | 该前缀开了鉴权，换 dapi/fapi/trade/user 变体逐个对照 |
| curl 000 / TLS reset | 出口问题，换出口重试，不是站点修复 |
| v2 与 v3 都 200 且 paths 相同 | 同一漏洞，合并上报 |

## 5. 复用方式
优先直接复用 KB 891 的探测脚本，只换目标与前缀：
```
bash aeget_springdoc_apidocs_actuator_health_unauth.sh https://<TARGET> /futures/dapi/market
```
脚本会顺带跑 `/v2/api-docs`、swagger-config、swagger-ui、其余 actuator 端点，并按关键字筛出只读接口。

## 6. 后续利用方向（只读优先）
1. 用 v3.json 的 `paths` + `components.schemas` 做精确参数构造，先跑零凭据只读 GET
   （行情、币种、合约参数在这套模板里本就公开，不算漏洞）。
2. 关注 public 命名空间里的 **user 级** 接口（`*/settings/user/{userId}`、`detail`、`export` 等）：
   用自己的账号 A 取 userId_A，再换 userId_B 只读一次；**返回他人数据才叫 IDOR**，未验证前不要写成漏洞。
3. 若该部署是"226 paths 含 /admin/*"的构建，再考虑 `%61dmin` / `%61ctuator` 单次编码绕过
   （必须 `curl --path-as-is`，否则客户端归一化造成假阴性）。本台 44 paths，未见 admin 面。

## 7. 资产侧结论
同一白标模板已至少在 4 台不同域名上复现（48/71 schemas 构建 ×3 + 本台 44/68 构建），
且本台是**交易所正式主站而非测试白标**，应作为**产品级/供应商级模板缺陷**推动修复
（让文档与 actuator 在网关前缀下走统一白名单），而不是按单站配置失误处理。