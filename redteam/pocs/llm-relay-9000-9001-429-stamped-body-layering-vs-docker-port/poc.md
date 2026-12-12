# 明文 HTTP LLM 反代 9000/9001：端口判型（非容器控制面）+ 429 盖章/body 分层指纹

## 0. 适用场景
遇到高位端口（9000/9001、8000、3000 一类）返回 `429 + 很短/空的 body`，第一反应容易误判成两种东西：
- 「是不是 Docker Engine API / Portainer 控制面？能不能读容器 env / 起容器？」
- 「429 是不是某个 WAF/边缘在限流？没戏了？」

本条给出**一次跑完就能定性的判型流程**，并记录 LLM 反代特有的「状态统一盖章、body 逐层透传」指纹。

## 1. 前置条件
- 目标 9000/9001 TCP 可达；**明文 HTTP**（打 https 会 TLS 握手失败，这本身是正向证据，不是端口关闭）。
- 无需任何凭据 / API key / Cookie。
- **必须 `curl --noproxy '*'` 直连**：走本机或平台流量代理会拿到代理错误页、body 被改写、出口 IP 变化，是这一类判型最常见的假阴性来源。
- 只用 GET/TRACE/OPTIONS 等只读方法，不构造写请求。

## 2. 判型步骤（按序执行，每步都用无条件端点或框架级端点，别用业务路径）

### Step 0 明文确认
```bash
curl -sS --noproxy '*' -m 10 -o /dev/null -w '%{http_code}\n' https://<TARGET_IP>:9000/v1/models
# 期望：curl: (35) TLS connect error: wrong version number  → 该端口只有明文监听
```

### Step 1 排除 Docker Engine API（两个无条件判据）
`/_ping` 是 Docker daemon 的**无条件端点**：只要是真 Docker Engine，无论有没有容器、鉴权怎么配，都应返回 `200` + 正文 `OK`。
```bash
curl -sS --noproxy '*' -D - -m 10 http://<TARGET_IP>:9000/_ping
curl -sS --noproxy '*' -D - -m 10 http://<TARGET_IP>:9000/version
```
- 真 Docker 判据：`/_ping` → 200 `OK`；`/version` → 200 + `{"ApiVersion":"1.4x",...}` + `Api-Version` 响应头。
- 本实例：`/_ping` → **429 / Content-Type: application/json / Content-Length: 0 / 空 body，无 pong**；`/version` → **429 / 0B，无 ApiVersion JSON、无 Api-Version 头** ⇒ **确定性排除 Docker daemon**（不是「权限不足」，是根本不是这个服务）。

### Step 2 排除 Portainer（含未初始化 setup 窗口）
```bash
curl -sS --noproxy '*' -D - -m 10 http://<TARGET_IP>:9000/api/status
curl -sS --noproxy '*' -D - -m 10 http://<TARGET_IP>:9000/api/users/admin/check
```
- 真 Portainer：`/api/status` 返回自身状态 JSON（Version/InstanceID 等）；未初始化时 `/api/users/admin/check` 回 `404` + `No administrator account found`（即所谓 setup 窗口）。
- 本实例：`/api/status` → 429 / 117B，body 是
  `{"type":"error","error":{"type":"not_found_error","message":"Not found"},"request_id":"req_011..."}`
  —— 这是 **Anthropic 的错误信封**，不是 Portainer 结构 ⇒ **排除 Portainer**。

### Step 3 正向确证：它是 LLM 反代，且请求真实打到上游
```bash
curl -sS --noproxy '*' -D - -m 15 -H 'Host: <SITE_VHOST>' http://<TARGET_IP>:9000/v1/models
```
命中形态（本实例 429 / 323B）：
```json
{"type":"error","error":{"type":"invalid_request_error",
 "message":"This organization has been disabled. An organization admin can appeal at https://console.anthropic.com/appeal",
 "details":{"error_code":"organization_on_hold","appeal_url":"https://console.anthropic.com/appeal"}},
 "request_id":"req_011C..."}
```
判据：
- `type/error/details/request_id` 是 Anthropic 官方信封结构；
- `request_id` 以 **`req_011`** 开头 = Anthropic 真实 request id 格式 ⇒ 请求真的到达上游，不是本地伪造；
- `organization_on_hold` / "This organization has been disabled" ⇒ 上游组织被停用（敏感上游状态泄露）。
- 旁证：`POST /v1/chat/completions` 回同款组织停用信封并带 `"Reference: TS-xxxx"`；`POST /v1/messages` 回 `{"error":"服务暂不可用"}`（中文运营文案）。

### Step 4 分层结构指纹（本条最关键的可复用判据）
对同一入口换方法/路径，**逐个比较 body 来源**，不要只看状态码：

| 请求 | 状态行 | body | body 实际来源 |
|---|---|---|---|
| `TRACE /` | 429 | 557B `<title>405 Not Allowed</title>...<center>cloudflare</center>` | Cloudflare / 边缘的 405 页 |
| `OPTIONS /v1/models` | 429 | 132B `{"type":"error",...,"message":"Method Not Allowed"}` | 中间层的 405 信封 |
| `GET /api/status` | 429 | 117B `{"type":"error","error":{"type":"not_found_error",...},"request_id":"req_011..."}` | 上游 Anthropic 404 |
| `GET /v1/models` | 429 | 323B `organization_on_hold` 信封 | 上游 Anthropic 组织状态 |
| `POST /v1/chat/completions` | 429 | 261B 组织停用信封 + `Reference: TS-...` | 另一中转/上游层 |

判据：
- **若**是统一边缘/WAF 拦截，所有请求的 body 必须同质（同一个拦截页、同一份 JSON）。
- 此处 **HTTP 状态码被统一改写成 429，而 body 分别来自 4 个不同层** ⇒ 429 是 **Broker 应用层「盖章」**，body 是**逐层原样透传**；由此可反推链路结构：`Cloudflare → 本地 Broker(Express/Go) → 上游 Anthropic`。
- 辅助判据：`Retry-After: 0` 恒定；轮换 18 个不同 `X-Forwarded-For` 结果零变化 ⇒ 不是按客户端 IP 的常规边缘限流（对照 kb#1214：本地层大量路径统一 `429 + Content-Length: 0`，随机路径同样如此）。

### Step 5 结论边界（写报告时必须带上）
- **正面**：明文 HTTP ⇒ 经该入口传输的 API key 与请求内容是路径上任何人可读（本实例无 TLS 监听）。
- **负面（重要）**：该端口 **不是容器控制面** —— Docker Engine 无条件端点 `/_ping`/`/version` 全阴、Portainer `/api/status` 返回 Anthropic 信封、nuclei `exposed-docker-api`/`docker-daemon-exposed`/`misconfigured-docker`/`exposed-dockerd`/`portainer-panel` 两端口 0 命中 ⇒ **不能用它读容器 env / 执行命令 / 起容器**。别把 9000 端口一律当 Docker daemon。

## 3. 成立 / 证否
- 成立（判型为「明文 LLM 反代 + 上游状态泄露」）：`/_ping` 非 `OK`、`/version` 无 ApiVersion、`/api/status` 回 Anthropic 信封，同时 `/v1/models` 回 `organization_on_hold` + `req_011` request_id；且 TRACE/OPTIONS/api-status/models 四份 body 互不同源。
- 证否：`/_ping` 回 200 `OK`（则确为 Docker，转向容器面，另见 MinIO/Portainer 相关条目）；或 `/v1/models` 回 401 `authentication_error`/`invalid_api_key`（反代存在但需凭据，上游状态不可匿名读）；或所有异常路径 body 完全同质（则是统一边缘拦截，不能推断分层）。

## 4. 失败时常见原因（踩坑清单）
1. **走了代理**：拿到代理页 / body 被改写 / 出口变化 → 所有判据失真。必须 `--noproxy '*'`。
2. **打 https 后判定「端口不通」**：`wrong version number` 是「有明文监听」的证据，不是不通。
3. **只看 429 就收手**：会漏掉 body 分层这一最有价值的信息。429 只是被改写的状态，正文才是证据。
4. **用业务路径判型**：本地层可能对所有未知路径统一 `429 + Content-Length: 0`（见 kb#1214 的坑）。判型必须用 `/_ping`、`/version`、`/api/status` 这类**无条件/框架级端点**。
5. **只测一个端口**：9000/9001 常为同一套服务双实例，两端口都打一遍才能确认「双端口同构」而非单点。
6. **`Host` 头缺失**：部分部署需要真实 vhost 才能路由到 Broker；裸 IP 无 Host 可能落到边缘默认分支。

## 5. 同源已知面（避免重复投入）
- 同主机 9000/9001 的「无认证 `POST /v1/messages` → 200 mock 回放」与「上游组织封禁状态泄露」本体：见 **kb#575**（task#162）。
- 同主机 9000/9001 本地 Express 层 `GET/POST /stats` 匿名可读可写、XFF 落盘、`/register` 匿名 DCR 但 `/token` 死端点：见 **kb#1214**（task#163 / finding 1320）。
- 同主机 8000 端口 GoFrame token 池后台 `/admin-api/info` 未认证版本泄露 + CORS 通配：见 **kb#530**。
- 本条只沉淀「端口判型 + 429 盖章/body 分层指纹 + 容器控制面确定性排除」，与上述条目互补，不重复。