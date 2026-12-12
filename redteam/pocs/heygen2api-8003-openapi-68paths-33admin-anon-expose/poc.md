# HeyGen2API :8003 匿名暴露完整 OpenAPI（68 路径 / 33 条 /admin）与 Swagger UI、管理 SPA 壳、账号池运行态

## 一句话
目标高位端口上的 **HeyGen2API v0.2.0** 把 `/openapi.json`（60,051B）、`/docs`（Swagger UI）、`/admin`（120,844B 管理 SPA 壳）、`/`（701B 运行态 JSON）全部匿名 200 开放；OpenAPI 共 **68 条路径，其中 33 条 `/admin/**` 管理接口**，且 `components.securitySchemes = {}`（未声明任何鉴权方案）。同一时刻 `/admin/api/*` 与 `/v1/*` 逐路由 401 ⇒ 属**文档与前端未收口**，不是全站无鉴权，未取得任何后台数据。

## 前置条件
1. 目标端口 HTTP 明文可达（本例 `:8003`，由 1–65535 全端口扫描新发现，naabu `-rate 2000 -timeout 1000` 35.5s 完成，nc -z 三种参数组合复核一致）。
2. **零账号 / 零 Cookie / 零 Authorization / 零 API Key**。
3. 必须 `curl --noproxy '*'` 直连（走本地或平台 mitm 代理会改写响应/命中缓存，造成 200→403/502/000 的假阴性，这是本案第一号失败原因）。
4. 全程只读 GET，**禁止**调用 `/admin/api/api-key`、`/admin/api/proxy`、`/admin/api/heygen/*`、`/v1/accounts/{id}/pay/*` 等写接口。

## Step 0 指纹（先确认打对了应用）
```bash
H=http://<target>:8003
curl -sS --noproxy '*' "$H/" | head -c 400
```
判据：`200` / JSON / 含 `"service":"heygen2api"`、`"version":"0.2.0"`、`"model":"seedance/2.0"`。

## Step 1 主判据：匿名读完整 OpenAPI（一发定论）
```bash
curl -sS --noproxy '*' -D hdr.txt -o openapi.json \
  -w '%{http_code} %{content_type} %{size_download}\n' "$H/openapi.json"

python3 - <<'EOF'
import json
d = json.load(open('openapi.json'))
print('openapi:', d['openapi'], '| title:', d['info']['title'], d['info']['version'])
print('paths:', len(d['paths']))
adm = [p for p in d['paths'] if p.startswith('/admin')]
print('admin paths:', len(adm))
print('securitySchemes:', d['components']['securitySchemes'])
for p in adm: print('  ', p, sorted(d['paths'][p].keys()))
EOF
```
**实测判据**
- `HTTP/1.1 200 OK`、`content-type: application/json`、`content-length: 60051`。
- `openapi: 3.1.0`；`info.title = "HeyGen2API"`；`info.version = "0.2.0"`。
- `paths` 共 **68** 条，其中 **33** 条 `/admin/**`。
- `components.securitySchemes = {}`（关键：空对象，不是缺失字段）。

### 33 条 /admin/** 的结构（做什么，比接口名更重要）
| 面 | 方法+路径 | 危害含义 |
|---|---|---|
| 管理 API Key | `GET/POST/PUT /admin/api/api-key`、`POST /admin/api/api-key/regenerate` | 读取/改写/重置后台管理密钥 |
| 上游代理 | `PUT /admin/api/proxy`、`POST /admin/api/proxy/test` | 改上游出口（流量劫持/凭据外带） |
| HeyGen 登录注入 | `POST /admin/api/heygen/auth/magic-link/{start,start-batch,complete,complete-batch,preview,auto-batch}`、`GET .../auto-batch/{job_id}` | 批量注入 HeyGen 账号 magic-link 登录 |
| 账号池 | `GET/POST /admin/api/accounts`、`DELETE/PATCH /admin/api/accounts/{account_id}`、`POST .../refresh-all`、`POST .../{account_id}/{activate,refresh,refresh-credits}`、`POST .../pay/link`、`GET .../pay/prices` | 增删改账号、激活、刷新额度、绑支付 |
| 缓存文件 | `GET/DELETE /admin/api/cache`、`GET /admin/api/cache/files`、`DELETE /admin/api/cache/files/{filename}`、`POST/PUT /admin/api/cache/max` | 删文件/改缓存上限 |
| 业务面 | `GET /admin/api/dashboard`、`/models`、`/pricing`、`POST /pricing/quote`、`POST /playground`、`GET /tasks`、`GET /tasks/{task_id}`、`GET /tasks/{task_id}/events`、`POST /login`、`POST /logout`、`GET /me` | 看板、任务、计价 |

另有 35 条 `/v1/**` 用户面：`/v1/accounts`、`/v1/accounts/{id}/pay/{claim,complete,pro99,release}`、`/v1/chat/completions`、`/v1/images/generations`、`/v1/videos/generations`、`/v1/files/{filename}`、`/v1/credits`、`/v1/pricing`、`/v1/models/refresh` 等。

## Step 2 UI 副本同样匿名（可直接点调 68 个接口）
```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{content_type} %{size_download}\n' "$H/docs"
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$H/health"
```
判据：`/docs` → 200 / `text/html` / 1009B（Swagger UI 壳，引用 `/openapi.json`）；`/health` → 200 / 38B。

## Step 3 根路径自曝运行态（最有业务价值的一段）
```bash
curl -sS --noproxy '*' "$H/"
```
实测 200 / 701B：
```json
{"service":"heygen2api","version":"0.2.0","model":"seedance/2.0",
 "accounts":{"total":38,"usable":38,"active_id":"acc_6d5b338d349c","credit_pool":0},
 "public_base_url":"http://<target>:8003","endpoints":{...}}
```
判据：`accounts.total` 与 `usable` 相等且非 0（本例 38/38）、`active_id` 为内部账号 ID 形态 `acc_<12hex>`、`credit_pool` 存在。泄露内容 = 账号池规模、当前激活账号内部 ID、信用池余量、模型名。

## Step 4 管理前端静态壳未鉴权
```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{content_type} %{size_download}\n' "$H/admin"
```
判据：200 / `text/html` / 120,844B，正文以 `<!DOCTYPE html><html lang="zh-CN">` 开头 —— 完整管理 SPA 匿名可取（内部含 admin 路由表与后端 contract，等于再拿一份后台功能地图）。

## Step 5 鉴权对照（必做，决定定级与结论边界）
```bash
for p in /admin/api/dashboard /admin/api/me /admin/api/api-key; do
  echo -n "$p -> "; curl -sS --noproxy '*' -w ' %{http_code} %{size_download}\n' "$H$p"; done
for p in /v1/accounts /v1/credits /v1/cache/stats; do
  echo -n "$p -> "; curl -sS --noproxy '*' -w ' %{http_code} %{size_download}\n' "$H$p"; done
```
**实测判据（口径固定，勿记错字节数）**
- `/admin/api/*` → `401` / **33B** `{"detail":"admin login required"}`
- `/v1/*` → `401` / **28B** `{"detail":"Invalid API key"}`
- `/admin` 页面 200 与 `/admin/api/*` 401 **并存** ⇒ 逐路由判定真实生效，非统一拦截墙。

## 影响与定级（medium）
- 匿名可读的是**接口蓝图 + 管理前端壳 + 运行态统计**，不含任何后台数据，也未调用任何写接口 ⇒ 不按 high。
- 但 33 条管理接口的完整方法+路径+参数结构匿名公开；**`securitySchemes` 为空**会误导所有按这份 OpenAPI 生成的客户端/扫描器默认不带鉴权头去请求全部管理端点，实际放大后台暴露面。
- 对「后台管理权限」目标构成直接可派入口：`/admin/api/login`（POST）是其后唯一认证入口，弱凭据/口令验证应打这一个点，其余 32 条在未登录态下全 401。

## 证伪条件（任一成立则本结论不成立）
1. `GET /openapi.json` 返回 401/403；
2. `components.securitySchemes` 非空（如声明了 HTTPBearer/X-API-Key）；
3. `GET /docs` 返回 404（docs 被关）；
4. `GET /admin` 返回 401；
5. `GET /` 不含 `accounts`/`active_id` 字段。
实测五项均为反例。

## 失败时常见原因
1. **走了代理** —— 200 变 403/502/000 或被缓存返回旧体；必须 `--noproxy '*'` 直连（最常见）。
2. 用 HTTPS 打该端口 —— 该口是 HTTP 明文，TLS 直接失败。
3. 打错端口 —— 同宿主还有多个独立系统（不同产品），OpenAPI 判据（体积/title/path 数）**不可互抄**；先看 `info.title` 是否 `HeyGen2API`。
4. 只看到 `/docs` 200 就下结论 —— 必须解析 `/openapi.json` 的 `paths` 与 `securitySchemes`，`/docs` 只是个壳。
5. 看到 `/admin/api/*` 401 就判定「没洞」—— 文档面与数据面是两条独立策略，必须分开测。
6. 定制 FastAPI 关闭 docs（`openapi_url=None`）时 `/openapi.json` 404，可试 `/api/openapi.json`、`/openapi.yaml`。

## 与其他同宿主系统的区别（避免误套）
本类服务常见于同一台机器的多个高位端口，每个端口是**完全独立的产品/实现**。识别锚点只有三个：`info.title`、`/` 根路径 `service` 字段、`/openapi.json` 的 path 数与 admin 前缀数。三处任一不符即不是本条目。

## 请求预算
约 10 发 GET 即可定论（1 根路径 + 1 openapi + 2 文档/健康 + 1 admin 壳 + 6 条 401 对照）。文档面确认后，剩余预算应全部投给 `/admin/api/login` 的弱凭据验证，不要重复拉文档。