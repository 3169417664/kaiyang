# 内部 AI 投顾助手（FastAPI）未认证暴露 OpenAPI 规范 + 版本 / 健康元数据

## 0. 一句话

内部工具站（Google OAuth 之后的顾问面）把 `/openapi.json`、`/docs`、`/redoc` 与自建的 `/version`、`/health` 放在鉴权之前：
未认证拿到**整份内部 API 规范**（29 path / 32 operation，含客户列表、会话、曲线计算、labs-office 写面、ask/deep）
以及**源码版本标识 + 所用 LLM 模型 + 数据库/密钥加载状态**。业务端点本身 401，故为 info-leak（low），不含数据读取。

## 1. 实测回显（零 Cookie / 零 Authorization / --noproxy '*'）

```
GET  /openapi.json  -> 200  application/json  34434 B
     {"openapi":"3.1.0","info":{"title":"Charlie","version":"0.1.0"},"paths":{...}}
GET  /version       -> 200  48 B
     {"git_sha":"a709e17","model":"gemini-3.6-flash"}
GET  /health        -> 200  55 B
     {"database":true,"model":"gemini-3.6-flash","key":true}
GET  /healthcheck   -> 200  15 B   {"status":"ok"}
GET  /docs          -> 200  text/html  2120 B
GET  /redoc         -> 200  text/html  2002 B

--- 对照（数据面有鉴权，证明暴露的是规范/元数据而非客户数据）---
GET  /advisor/clients -> 401  {"detail":"no autenticado"}
GET  /me              -> 401  {"detail":"no autenticado"}
GET  /meta            -> 401  {"detail":"no autenticado"}
GET  /curvas          -> 302  (跳登录页)
```

## 2. 规范里泄露的完整路由表（解析 `/openapi.json` 得）

`info.title=Charlie`、`info.version=0.1.0`、`openapi=3.1.0`；
**`components.securitySchemes` 为空**（规范未声明鉴权方案，但运行时有 OAuth 校验）→ 光看规范无法得知鉴权类型，只能从 401 响应与前端推。

```
GET    /                                                       Page
GET    /advisor/clients                                        Advisor Clients        <-- 顾问客户列表
GET    /api/v1/health/liveness                                 Liveness
GET    /api/v1/health/readiness                                Readiness
POST   /ask/deep                                               Ask Deep               <-- 深度问答（LLM）
GET    /auth/callback                                          Auth Callback
GET    /auth/google                                            Auth Start
POST   /auth/logout                                            Auth Logout
GET    /conversations                                          List Conversations
GET    /conversations/{conversation}                           Read Conversation
PATCH  /conversations/{conversation}                           Rename Conversation
DELETE /conversations/{conversation}                           Delete Conversation
POST   /conversations/{conversation}/messages/{seq}/feedback   Report Answer
DELETE /conversations/{conversation}/messages/{seq}/feedback   Unrate Answer
GET    /curvas                                                 Curves Page
GET    /curves                                                 Curve Listing
GET    /curves/{curve_id}                                      Curve
GET    /curves/{curve_id}/at/{settlement}                      Curve On
GET    /curves/{curve_id}/series                               Curve Series
POST   /curves/{curve_id}/what-if                              Curve What If
GET    /health                                                 Health
GET    /healthcheck                                            Readiness
GET    /labs-office                                            Office Page
GET    /labs-office/graph                                      Office Graph
GET    /labs-office/subjects                                   Office Subjects
GET    /labs-office/subjects/{kind}/{symbol}                   Office Subject
PUT    /labs-office/subjects/{kind}/{symbol}/view              Correct Office View   <-- 写面
POST   /labs-office/subjects/{kind}/{symbol}/view/revert       Revert Office View    <-- 写面
GET    /login                                                  Login Page
GET    /me                                                     Me
GET    /meta                                                   Meta
GET    /version                                                Version
```

统计口径：**29 个 path / 32 个 operation**（原始发现记录写作 28 path，属采样/口径差异，报数时注明按 path 还是按 operation）。

## 3. 复现脚本（可直接改成别的 FastAPI 内部站）

```bash
#!/usr/bin/env bash
# usage: ./probe.sh https://<TARGET_HOST>
H="${1:?usage: $0 https://host}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64)'

echo '== 1) 规范 / 版本 / 健康（零凭据）=='
for p in openapi.json version health healthcheck docs redoc; do
  printf '%-14s ' "$p"
  curl -sk --noproxy '*' -A "$UA" -m 20 -o "/tmp/$p.out" \
       -w 'code=%{http_code} size=%{size_download} ct=%{content_type}\n' "$H/$p"
done
head -c 200 /tmp/openapi.json.out; echo
echo '-- version:'; cat /tmp/version.out; echo
echo '-- health :'; cat /tmp/health.out;  echo

echo '== 2) 解析攻击面 =='
python3 - <<'PY'
import json
s=json.load(open('/tmp/openapi.json.out'))
print(s.get('openapi'), s.get('info'))
p=s.get('paths',{})
print('paths',len(p),'ops',sum(1 for v in p.values() for m in v if m in ('get','post','put','patch','delete')))
for path,v in sorted(p.items()):
    for m,o in v.items():
        if isinstance(o,dict):
            print(f"{m.upper():6} {path:55} {o.get('summary','')} sec={o.get('security')}")
print('schemes',json.dumps((s.get('components') or {}).get('securitySchemes',{})))
PY

echo '== 3) 数据面对照（决定定级）=='
for p in advisor/clients me meta; do
  printf '%-18s ' "$p"
  curl -sk --noproxy '*' -A "$UA" -m 15 -w 'code=%{http_code}\n' "$H/$p"
done
```

## 4. 判据

| 观察 | 结论 |
|---|---|
| `/openapi.json` 200 + `application/json` + 首字符 `{` + 含 `"openapi":"3.1.0"` | 规范未认证泄露成立 |
| `/version` 200 且回 `git_sha` / 模型名 / 构建号 | 源码版本情报泄露成立（可拿 sha 去公开仓库对源码） |
| `/health` 200 且回 `database:true` / `key:true` | 后端依赖与密钥加载状态泄露成立 |
| 业务 GET（`/advisor/clients`、`/me`、`/meta`）无凭据 401 `no autenticado` | 数据面有鉴权 → 本条只算攻击面地图，**low** |
| 任一业务 GET 200 回真实数据 | 升级 `unauthorized`，另立高危条目 |
| 200 但 `text/html` / 首字符 `<` / 内容含代理提示 | 拿到的是代理页或挑战页，**不算**（最大误报源） |
| `/docs` 404 但 `/openapi.json` 200 | 只关了 UI，规范仍泄露，照样成立 |

## 5. 价值与下一步（需另行验证，本条未证明）

1. **精确管理面地图**：`/advisor/clients`、`/conversations*`、`/labs-office/subjects/{kind}/{symbol}/view`（PUT）、`/ask/deep` 的函数名+参数模型全公开，省掉盲扫目录与猜参。
2. **版本定位**：`git_sha` 可去公开代码托管搜同产品其它包（前端 bundle、CI 产物），做源码级差异，找规范里未出现的隐藏路由；`model: gemini-*` 说明除 OAuth 外还有一条 LLM 上游密钥链路值得关注。
3. **`key:true` 的含义**：后端 LLM/API 密钥已加载 → 优先找内部回显或越权，而不是猜口令。
4. **OAuth 面**：`/auth/google`、`/auth/callback` 的 `state` 校验、回跳白名单、前端 bundle 里的 client_id / 后端地址，是下一个切入点。
5. **写面优先**：`PUT /labs-office/subjects/.../view`、`/curves/{id}/what-if` 一旦拿到任何有效会话，先测越权写与横向。

## 6. 修复建议

- 生产关闭 `openapi_url`（`FastAPI(openapi_url=None, docs_url=None, redoc_url=None)`）或整体挂在鉴权中间件之后；
- `/version`、`/health` 只回 `ok`/`alive` 一类布尔值，不要回 `git_sha`、模型名、`database`/`key` 状态；
- 内部工具站与客户业务站分域部署，内部面加 IP 白名单 / VPN / Cloudflare Access，不要单靠 OAuth 登录页当前端门。

## 7. 关联

- 同组织另一个 FastAPI 后端（客服聊天域）的同类条目，泄露的是 backoffice 管理面（prompt/fact/zendesk）：`chat-iol-fastapi-openapi-unauth-backoffice-map`（kb id 1612）。两者是**不同 host、不同角色、不同泄露面**，故分条登记；复用手法一致，只有 path 与判据细节不同。
- 通用批量测绘脚本：`fastapi-openapi-未授权测绘-openapi.json-泄露全端点-按-security-标记自动分类实测`（kb id 402）。
- 本类要点：`securitySchemes` 为空 ≠ 无鉴权，也 ≠ 全裸；必须用业务端点 401/200 做对照才能定级。