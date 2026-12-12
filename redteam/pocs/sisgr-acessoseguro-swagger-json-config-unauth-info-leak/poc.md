# SISGR ACESSOSEGURO API — Swagger 规范与 /config 匿名泄露

## 指纹
- 前端：JBoss EAP7 / Undertow（错误页回 "Bad Request" 裸文本），API 前缀 `/api/`
- Swagger 2.0，`info.title` = "SISGR ACESSOSEGURO API"，`info.description` = "Api dos serviços do Sisgr"
- `host` 字段为内网命名（如 `acessoseguro.<内网域>`），`basePath` = `/`

## 复现请求（零凭据）

### 1) Swagger 规范
```
GET /api/swagger.json HTTP/1.1
Host: acessoseguro.sso.<org>
Accept: application/json
```
回显（实测）：
```
HTTP/1.1 200 OK
Content-Type: application/json
Content-Length: 56197

{"swagger":"2.0","info":{"description":"Api dos serviços do Sisgr","version":"1.0","title":"SISGR ACESSOSEGURO API"},
 "host":"acessoseguro.<内网域>","basePath":"/",
 "paths":{
   "/auth/userinfo":{...},
   "/auth/token":{"post":{...}},
   "/processos/listar":{...},
   "/usuario/listar":{...},
   ...共 22 个 path...
 }}
```

### 2) 应用配置
```
GET /api/sisgr/config HTTP/1.1
Host: acessoseguro.sso.<org>
Accept: application/json
```
回显（实测，len=74）：
```
HTTP/1.1 200 OK
{"recaptchaKey":"<REDACTED>","coarse":false}
```

## 判据
- 200 + `application/json` + 完整 `"swagger":"2.0"` 文档即成立；`/config` 200 + 含 `recaptchaKey` 的 JSON 即成立。
- 反向对照：`GET /api/sisgr/<随机串>` → 404 空体；对已知端点发无凭据 POST → 400 Undertow "Bad Request"（路由存在、鉴权/参数未过），**不要**把 400 当越权。

## 失败排查
| 现象 | 原因 / 处理 |
|---|---|
| 403 / 连接重置 | 前置 WAF；试矩阵参数 `;x=.json` + curl `--path-as-is`，或原生 TLS 直连源站 |
| 200 但正文是 HTML/登录页 | 网关拦截或本机代理页污染 → `--noproxy '*'`，Python `trust_env=False` |
| 404 | 路径不对：试 `/swagger.json`、`/api/v1/swagger.json`、`/v2/api-docs`、`/api/doc.json` |
| 拿到 swagger 但端点全 401 | 本层只是信息泄露，价值在于按 schema 精确构造认证请求继续测试 |

## 后续用法
1. 以 swagger 的 parameters/definitions 生成 `/auth/token`、`/auth/code` 的合法请求体，测试认证流程缺陷（默认弱口令、验证码可空、token 可伪造）。
2. 用 `recaptchaKey` 判断验证码厂商与站点 key，走 headless + enterprise/token 注入路线。
3. `/processos/listar`、`/usuario/listar` 等业务列表端点按 schema 逐个验证是否缺失鉴权（注意区分 400/401 与 200 业务数据）。

## 影响
未授权泄露内部 API 全清单、入参结构、内网主机名与前端配置，直接压缩后续攻击面枚举成本；本身不授予权限（medium）。