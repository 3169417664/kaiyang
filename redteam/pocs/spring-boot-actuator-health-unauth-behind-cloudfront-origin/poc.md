# Spring Boot Actuator /health 匿名可读（CloudFront 前置源站）

## 0. 背景与结论

- 目标主机：业务 API 子域，位于 CloudFront 分发（dcby1s8rpda84.cloudfront.net）之后
- 后端：Java / Spring Boot（本次由 actuator 响应体与 media type 反推，非猜测）
- 结论：Actuator 未关闭且未加鉴权，`/actuator/health` 匿名 200
- 影响面：low（health 本身信息量低）；真实价值是首次确认该任务面上的 **Spring 管理面入口**成立，可续探 env / heapdump / mappings

## 1. 复现（零凭据）

```bash
# 主判定
curl -sk --noproxy '*' -A "Mozilla/5.0" -D - \
  https://<API_HOST>/actuator/health
```

实测回显（原样）：

```
HTTP/2 200
content-type: application/json;charset=UTF-8
content-length: 15

{"status":"UP"}
```

请求未携带任何 Cookie / Authorization / 自定义鉴权头。

原始请求形态：

```
GET /actuator/health HTTP/2
Host: <API_HOST>
User-Agent: <ARTEX_UA>
```

## 2. 边缘对照（区分"后端真实路由"与"CDN 伪造页"）

CDN 前置时，200 必须做对照才可信。

```bash
# a) 业务根路径：应回业务 JSON，证明主机活着
curl -sk --noproxy '*' -A "Mozilla/5.0" -w '\n%{http_code} %{size_download}\n' \
  https://<API_HOST>/
#   实测 → 200 / 16B
#   {"code":"00000"}

# b) 不存在的路径：边缘应自己报错，而不是 catch-all 200
curl -sk --noproxy '*' -A "Mozilla/5.0" -D - -o /dev/null \
  https://<API_HOST>/debug/pprof/
#   实测 → 500 / 0B / x-cache: Error from cloudfront
```

同主机其它路径的实测结果（均为 500/0B + `x-cache: Error from cloudfront`）：

- `GET /debug/pprof/`
- `POST /frontendAPI.do`
- `POST /report/<path>`

即：这些路径在边缘就被判定为不可回源，而 `/actuator/health` 被真实回源并返回了 Spring 的业务体 —— 因此 200 不是边缘伪造页。

## 3. 命中后的递进探测（按价值排序，逐个单发）

| 路径 | 期望/判据 | 价值 |
|---|---|---|
| `/actuator/health` | 200 `{"status":"UP"}` | 已确认；开 components 时泄 DB/H2/磁盘 |
| `/actuator/info` | 200 | 构建信息、git commit |
| `/actuator/mappings` | 200，含 `dispatcherServlets` | **最高**：全量路由 → 未授权业务接口清单 |
| `/actuator/env` | 200，含 `propertySources` | 配置、第三方 secret、明文口令 |
| `/actuator/configprops` | 200 | 同上，含数据源配置 |
| `/actuator/heapdump` | 200 + 大二进制 | 内存转储，可挖 token/凭据（请求重，注意预算） |
| `/actuator/jolokia/list` | 200 | 存在则可能操作 MBean |

失败态语义：

- `401` / `403` → 有 Spring Security 过滤器，`/health` 是白名单精确放行
- `404` + 长 HTML/SPA 页 → 被网关或 SPA 兜底吞掉，**不等于**端点不存在
- 可再试路径变体：`/actuator`、`/actuator/health/`（尾斜杠）、`/;/actuator/health`、`/..;/actuator/health`

## 4. 本次未覆盖（如实记录，勿当已证）

- 仅确认 `/actuator/health`。
- `env` / `heapdump` / `mappings` / `configprops` 因单意图请求预算上限（≤28 请求）用尽，**未测试**，不得记为阳性或阴性。
- 未获取任何 heapdump 或配置内容，未涉及任何凭据。

## 5. 常见失败原因

1. **走了系统代理**：拿到代理页 200 → 加 `--noproxy '*'`。
2. **边缘 catch-all**：CDN 对未知路径回 200 → 必做第 2 节对照。
3. **网关前缀**：应用挂在 `/api` 之类前缀后时，试 `/api/actuator/health`。
4. **只放行 health**：若仅 health 精确匹配放行，其余全 401，请转库内「仅精确放行 /health 时的利用边界（实测阴性）」条目，别在单点耗预算。