# Keycloak /auth 前缀下的 health 探针匿名暴露

## 判据三步

| 请求 | 期望（命中） | 说明 |
|---|---|---|
| `GET /auth/health/live` | 200 + JSON/纯文本 `UP` | 进程存活 |
| `GET /auth/health/ready` | 200 + `{"status":"UP","checks":{...}}` | 依赖就绪（db 等）|
| `GET /auth/metrics` | **404** | 阴性对照：不是整个前缀全放行 |
| `GET /auth/zzq-nosuch-<rand>` | **404** | 阴性对照：路由未注册 |

## 影响
- 服务存活与发布/重启窗口可被外部推断；
- 结合 console 页 `environment` JSON（loginRealm/authServerUrl/resourceVersion）可精确指纹化 Keycloak 构建；
- 本身不泄露凭据、无写面 —— 定 **low**，只作为后续口令/漏洞验证的靶标定位信息。

## 常见失败原因
1. 漏 `/auth` 上下文（legacy 部署）；2. 管理端点在独立端口；3. 302 到登录页被误判为 200。