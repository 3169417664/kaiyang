# FastAPI 客服后端 /openapi.json 未认证 → backoffice 管理 API 地图泄露

## 1. 现象

- `GET https://<chat-host>/openapi.json`（无 Cookie / 无 Authorization）→ `200`，`content-type: application/json`，约 45 KB。
- `GET /docs` → `200`（Swagger UI）、`GET /redoc` → `200`。
- 规范内容：`openapi: 3.1.0`，`info.title: FastAPI`，`info.version: 0.1.0`。
- 规模：25 个 path / 39 个 operation。其中 **11 个 path、25 个 operation 属于 `/api/backoffice/v1/*`**。

## 2. 泄露的 backoffice 路由（每条 security 均为 [{"HTTPBearer":[]}]）

```
GET    /api/backoffice/v1/prompts                              List Prompts
POST   /api/backoffice/v1/prompts                              Create Prompt
GET    /api/backoffice/v1/prompts/{key}                        Get Prompt
PATCH  /api/backoffice/v1/prompts/{key}                        Update Prompt
DELETE /api/backoffice/v1/prompts/{key}                        Delete Prompt

GET    /api/backoffice/v1/facts                                List Facts
POST   /api/backoffice/v1/facts                                Create Fact
GET    /api/backoffice/v1/facts/{key}                          Get Fact
PATCH  /api/backoffice/v1/facts/{key}                          Update Fact
DELETE /api/backoffice/v1/facts/{key}                          Delete Fact

GET    /api/backoffice/v1/incorrect-answers                    List Incorrect Answers
POST   /api/backoffice/v1/incorrect-answers                    Create Incorrect Answer
GET    /api/backoffice/v1/incorrect-answers/{ticket_id}        Get Incorrect Answer
PATCH  /api/backoffice/v1/incorrect-answers/{ticket_id}        Update Incorrect Answer Status
DELETE /api/backoffice/v1/incorrect-answers/{ticket_id}        Delete Incorrect Answer
GET    /api/backoffice/v1/incorrect-answers/zendesk/{ticket_id}  <-- Get Zendesk Conversation

GET    /api/backoffice/v1/eval-tests                           List Eval Tests
POST   /api/backoffice/v1/eval-tests                           Create Eval Test
GET    /api/backoffice/v1/eval-tests/{test_id}                 Get Eval Test
PATCH  /api/backoffice/v1/eval-tests/{test_id}                 Update Eval Test
DELETE /api/backoffice/v1/eval-tests/{test_id}                 Delete Eval Test

GET    /api/backoffice/v1/eval-runs                            List Eval Runs
POST   /api/backoffice/v1/eval-runs                            Start Eval Run
GET    /api/backoffice/v1/eval-runs/{run_id}                   Get Eval Run
```

公开面（同规范内，供对照）：`/`、`/version`、`/reply-ticket`、`/api/v1/chats/welcome-message`、
`/api/v1/chats/feedback`、`/api/v1/chats/attachments`、`/api/v1/chats-async`、
`/api/v1/chats/stream`、`/api/v1/chats/transcriptions`、`/api/v1/current-history`、
`/api/v1/handoff`、`/api/v1/zendesk-webhook`、`/api/v1/health/liveness`、`/api/v1/health/readiness`。

`components.securitySchemes`：`HTTPBasic`（basic）、`HTTPBearer`（bearer）。

## 3. 复现命令

```bash
# 1) 拉规范（必须绕开本地 fake-ip/代理，否则拿到代理页）
curl -sk --noproxy '*' -m 20 \
  -o openapi.json -w 'code=%{http_code} size=%{size_download} ct=%{content_type}\n' \
  https://<chat-host>/openapi.json

# 2) 结构化证据：版本 / 规模 / backoffice 路由清单
python3 - <<'PY'
import json
s=json.load(open('openapi.json'))
print(s['openapi'], s['info'])
print('paths', len(s['paths']),
      'ops', sum(1 for v in s['paths'].values() for m in v if m in ('get','post','put','patch','delete')))
for p,v in sorted(s['paths'].items()):
    if p.startswith('/api/backoffice'):
        for m,o in v.items():
            if isinstance(o,dict):
                print(f"{m.upper():6} {p:58} {o.get('summary','')} sec={o.get('security')}")
print('schemes', json.dumps(s.get('components',{}).get('securitySchemes',{})))
PY

# 3) 对照：管理接口本身是否也裸奔（决定定级）
curl -sk --noproxy '*' -m 20 -w '\ncode=%{http_code}\n' https://<chat-host>/api/backoffice/v1/prompts
# 期望 401 {"detail":"Invalid or missing token"}  -> 仅规范泄露

# 4) Swagger UI / ReDoc 开关
curl -sk --noproxy '*' -o /dev/null -w '/docs %{http_code} %{size_download}\n' https://<chat-host>/docs
curl -sk --noproxy '*' -o /dev/null -w '/redoc %{http_code} %{size_download}\n' https://<chat-host>/redoc
```

## 4. 判据

| 观察 | 结论 |
|---|---|
| `/openapi.json` 200 + 合法 JSON + 含 `/api/backoffice/*` | 规范未认证泄露成立 |
| backoffice GET 无 token → 401 `Invalid or missing token` | 数据面有鉴权，本条只算攻击面地图（low） |
| backoffice GET 无 token → 200 + 业务数据 | 升级为 unauthorized，另立高危条目 |
| 200 但 `text/html` / 首字符 `<` | 拿到的是代理页或错误页，不算 |

注意报数口径：按 path 计数与按 operation 计数不同，写清用的是哪个，避免与旧记录对不上。

## 5. 拿到地图后的利用方向（需另行验证，未在本条证明）

1. **找 Bearer**：`/reply-ticket`、`/api/v1/chats/stream`、`/api/v1/handoff`、`/api/v1/zendesk-webhook` 等公开接口里找 token 下发 / 日志回显 / 弱 JWT（FastAPI 常见 PyJWT HS256 + 弱密钥，离线爆破口令即可）。
2. **Zendesk 会话拉取**：`GET /api/backoffice/v1/incorrect-answers/zendesk/{ticket_id}`，ticket_id 若为顺序号即可横向枚举他人客服对话（含客户 PII）。
3. **提示词/Fact 库**：`/prompts`、`/facts` 可读可写，写权限意味着可投毒 LLM 客服输出（社会工程/钓鱼话术注入）。
4. 规范里 `components.schemas` 给全字段与 required，构造 body 不用猜。

## 6. 修复建议

- `/openapi.json`、`/docs`、`/redoc` 要么在生产关闭（`docs_url=None, redoc_url=None, openapi_url=None`），要么挂在鉴权之后。
- 管理 API 与对外 API 分域/分应用部署，管理面不要挂在公网同一 host 上。
- backoffice 使用独立、短时效、强密钥签名的 token，并对 ticket_id 类资源做归属校验（防 IDOR）。

## 7. 关联

- 通用批量测绘脚本：kb 402 `fastapi-openapi-未授权测绘-openapi.json-泄露全端点-按-security-标记自动分类实测`。
- 同类 OpenAPI 泄露案例：kb 936（SpringDoc `/v3/api-docs`）、kb 1225（springdoc 微服务）。