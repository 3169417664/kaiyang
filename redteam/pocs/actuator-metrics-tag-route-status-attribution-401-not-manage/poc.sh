# Actuator 指标「状态码维度 → 路由」精确归因法（防止把全局 401 误判成管理面独立鉴权层）

## 0. 适用与前置
- 目标为 Spring Cloud Gateway + Spring Boot Actuator v3，`/actuator/metrics/http.client.requests` 零凭据可读（暴露本体与判型见 kb#523，本条只讲**归因判据**，不重复漏洞本体）。
- 请求形态：`spring.cloud.gateway.route.id` / `spring.cloud.gateway.route.uri` / `http.status_code` / `application` / `http.method`（df 线构建实测的 tag 命名）。
- 零凭据、只读 GET；**必须** `curl --noproxy '*'`（走代理/本机 mitm 会得 000 或 TLS EOF，是最常见假阴性）；证书异常加 `-k`；单宿主间隔 ≥5s。
- 先做端点存活自证：不带 tag 的 `/actuator/metrics/http.client.requests` 必须 200 + metrics JSON。否则后面的 404 不可解释。

## 1. 组合 tag 查询（核心动作）

```bash
GW=https://<gateway>
curl -sS --noproxy '*' -k \
  "$GW/actuator/metrics/http.client.requests?tag=spring.cloud.gateway.route.id:df-auth&tag=http.status_code:401" \
  -w '\n[%{http_code} %{size_download}]\n'
```

**命中形态（本例实测 200 / 403B）**
```json
{"name":"http.client.requests",
 "measurements":[{"statistic":"COUNT","value":6.0}, ...],
 "availableTags":[
   {"tag":"spring.cloud.gateway.route.uri","values":["lb://df-auth"]},
   {"tag":"http.status_code","values":["401"]},
   {"tag":"application","values":["df-gateway"]},
   {"tag":"http.method","values":["POST","GET"]}]}
```
判据：200 + metrics JSON + `measurements[].statistic=COUNT` 有数值 ⇒ 该 routeId 在 401 上有真实计数（可归因）。

**未命中形态（本例 df-manage / df-client / df-payment 全部如此）**
```
HTTP 404 / 0B（空体，无 metrics JSON）
```
判据：404 + **空体** ⇒ 该 tag 组合不存在，即该路由没有该状态码记录。注意这不是"端点关闭"——端点本身已用无 tag 查询自证 200 有数据。

## 2. 判读规则（本条目要纠正的误判）
- `http.status_code` 是**全局聚合维度**：看到 `[...,401]` 只说明"这整条网关返回过 401"，**不能**推断任意一条路由（尤其 manage）有独立 401 鉴权分支。
- 必须 `route.id × http.status_code` 两两组合逐条过滤；只有 `COUNT > 0` 才能把该状态码归到该路由。
- 反向结论同样要留证：目标路由（本例 df-manage / df-client / df-payment）三条组合全部 `404 + 0B` ⇒ 「管理面存在独立 401 鉴权层」的判据不成立，不能据此上调管理面存在性。
- tag 名必须按构建取（老式 `routeId` vs df 线 `spring.cloud.gateway.route.id`）；写错 tag 名会得到 404 空体，与"无该状态码"不可区分 ⇒ 会读出假阴性。
- 多个 tag 的写法是**重复 `tag=` 参数**（`?tag=A&tag=B`），不要用逗号拼在一个参数里。
- 区分三种 404：① 本条的 `404 + 0B 空体`（维度组合不存在）；② `200 + {"code":404,"msg":"404 NOT_FOUND \"No static resource ...\""}`（框架静态兜底，不是 metrics）；③ 随机路径的 SPA 兜底 200+HTML。判读必须看 body 类型与体积。

## 3. 附带锚点：df-auth 明文参数门登录 handler

同一批实测定标出 df 线首个"明文参数门"形态的登录 handler：

```bash
curl -sS --noproxy '*' -k -X POST "$GW/df-auth/auth/login" \
  -H 'Content-Type: application/json' -H 'M: AA88' -H 'Ct: 2' -H 'x-sys: 0' \
  -H 'token: <AES 信封>' --data-binary '{"body":"<AES({})>"}'
```
实测：`HTTP 200 / 108B`，明文 `{"body":null,"msg":"密码参数缺失","code":400,"success":false}`，响应头 `x-ratelimit-remaining: 996`。

判据：能返回"密码参数缺失"= 请求已进入真实 handler 且**参数校验先于凭证校验**（此前 df 线只见 canned 5004 与加密体，属首次可分辨的明文参数门）。
阴性对照：`POST /df-auth/auth/login/backend` 空体 → 200/101B 明文 `{"code":404,"msg":"404 NOT_FOUND \"No static resource df-auth/auth/login/backend.\""}` ⇒ 该路径无 handler（ind 线管理登录路径不在 df-auth 下）。

边界（务必如实）：仅证明 handler 存在与参数门形态；未提交任何账号/口令、未取得登录态、未调用管理接口；字段契约只知"password 必填"这一条。不要据此声称可登录。

## 4. 常见失败原因
| 现象 | 原因 | 处置 |
|---|---|---|
| 看到 401 就判管理面有鉴权层 | 混用了全局聚合维度 | 按本条做 route.id × status_code 组合过滤 |
| 组合查询恒 404 空体 | tag 名写成老式 `routeId`/`status` | 从无 tag 查询的 `availableTags` 里抄精确 tag 名 |
| 200 但 body 是 `{"code":404}` 包装 | 打到了静态资源兜底，不是 actuator | 先自证 `/actuator` 的 Content-Type |
| 000 / TLS EOF / body 被改写 | 走了代理 | `--noproxy '*'` 直连 |
| 组合结果为空但端点有数据 | 该路由确实没有该状态码 | 结合 route.uri 清单确认路由名拼写 |
| 误把空体 404 当"实例重启" | 重启窗口是 `routes.count=0.0`，不是 tag 404 | 打 `/actuator/metrics/spring.cloud.gateway.routes.count` 交叉 |

## 5. 影响边界（诚实定级）
observed：零凭据只读即可把某状态码精确归到某条内部路由，反过来也能排除某路由存在某状态码分支；本例证实 401（COUNT=6）全部属 `lb://df-auth`，df 管理面/客户端/支付三条路由均无 401 记录。
未自证：不泄露凭据、环境变量、具体业务 handler 路径；不构成任何写面或资金链路入口；`/df-auth/auth/login` 仅为 handler 存在性锚点，未取会话。
定级：low（判据类信息，用于止损与防止误判升级）。