# FastAPI 服务匿名暴露 /openapi.json + /docs（7 端点 / 12 schema 全交底）

## 0. 一句话
目标以 FastAPI/Starlette + Uvicorn 部署，框架自带的文档面没有关闭：匿名 GET `/openapi.json` 返回完整 OpenAPI 3.1 规范（13611B），一次交底 **7 条端点**与 **12 个 schema**，其中包含账号画像的敏感字段模型与一个**写入端点** `POST /api/v1/collect`；`/docs` 的 Swagger UI 也匿名可达。数据面有 `X-API-Key` 校验（401 `invalid X-API-Key`），所以泄露的是**接口契约与字段模型**，不是真实数据。

## 1. 前置
- 目标可达（本例 `ap.<domain>` → `46.232.249.199`，Caddy 前置，HTTP/2）。
- **无需任何凭据**：零 Cookie、零 Authorization、零 API Key。
- 必须 `curl --noproxy '*'` 直连（平台 mitm 代理会改写 content-length / 文案，是本类目标最常见的假阴性来源）；串行间隔 ≥1.4s，全部只读 GET。

## 2. 复现

```bash
H='https://ap.<domain>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# ① 主判据：匿名拿规范（期望 200 | ~13611B | application/json）
curl -sS -k --noproxy '*' -A "$UA" -D hdr.txt -o openapi.json \
  -w '%{http_code}|%{size_download}|%{content_type}\n' "$H/openapi.json"

# 解析：端点清单 + schema 清单 + 哪些端点声明了 security
python3 - <<'PY'
import json
d = json.load(open('openapi.json'))
print('openapi =', d.get('openapi'))
print('info    =', d.get('info'))
print('servers =', d.get('servers'))
print('securitySchemes =', (d.get('components') or {}).get('securitySchemes'))
print('paths   =', len(d.get('paths', {})))
for p, ops in sorted(d['paths'].items()):
    for m, o in ops.items():
        if isinstance(o, dict):
            print('  %-5s %-34s security=%s  summary=%s'
                  % (m.upper(), p, bool(o.get('security')), o.get('summary')))
print('schemas =', list((d.get('components') or {}).get('schemas', {})))
PY

# ② 旁证：Swagger UI 与健康探针
curl -sS -k --noproxy '*' -A "$UA" -o docs.html -w '%{http_code}|%{size_download}\n' "$H/docs"
grep -o '<title>[^<]*</title>' docs.html
curl -sS -k --noproxy '*' "$H/healthz"

# ③ 阳性对照（界定泄露边界，必做）
curl -sS -k --noproxy '*' -o /dev/null -w '%{http_code}\n' "$H/api/v1/accounts?limit=1"
curl -sS -k --noproxy '*' -o /dev/null -w '%{http_code}\n' "$H/api/v1/channels"
#   → 401 {"detail":"invalid X-API-Key"}  => 数据面确实有 key 保护
```

### 实测回显（可逐字比对）
```
GET /openapi.json  → HTTP/2 200, content-type: application/json, content-length: 13611
{"openapi":"3.1.0","info":{"title":"UPI 用户画像采集服务","version":"1.0.0"},"paths":{...}}

GET /docs          → HTTP/2 200, 1027B, <title>UPI 用户画像采集服务 - Swagger UI</title>
GET /healthz       → HTTP/2 200, {"status":"ok"}
GET /api/v1/accounts?limit=1   → HTTP/2 401, {"detail":"invalid X-API-Key"}
GET /api/v1/channels           → HTTP/2 401, {"detail":"invalid X-API-Key"}
GET /                          → 404, 22B, {"detail":"Not Found"}（FastAPI 默认体）
```

## 3. 从 openapi.json 拿到的完整面

### 3.1 端点（7 条）
```
GET  /healthz
POST /api/v1/collect                              # 写入端点（Collect Endpoint）
GET  /api/v1/accounts                             # query: channel / limit(≤500, default 50) / offset
GET  /api/v1/accounts/{chatgpt_user_id}            # header x-api-key
GET  /api/v1/analysis                              # header x-api-key；按 A/B 分类（通过/未通过）做画像对比分析
GET  /api/v1/channels                              # List Channels
POST /api/v1/channels                              # Create Channel
```

### 3.2 schema（12 个）
```
AccountDetail, AccountOut, AnalysisResponse, ChannelCreate, ChannelOut,
CollectRequest, CollectResponse, DeviceOut, EndpointStatus,
GroupStats, HTTPValidationError, ValidationError
```

### 3.3 敏感字段交底（AccountOut / AccountDetail 原文）
```
chatgpt_user_id / account_id / email / name / account_created_at /
plan_type / has_previously_paid_subscription / country / DeviceOut / GroupStats
```
⇒ 直接说明该系统存的是 **ChatGPT 账号的邮箱、套餐类型、是否曾付费、国家、设备指纹** 等画像属性。
`components.securitySchemes` 与 `servers` 均为 `null`（规范未声明任何安全方案），这也是 FastAPI 默认配置的典型特征。

## 4. 判据
- **命中**：`/openapi.json` 无凭据 200 + `application/json` + 可解析的 `paths`/`components.schemas`；`/docs` 200 且是 Swagger UI。
- **阴性/证伪**：`/openapi.json` 返回 401/403，或返回 SPA 兜底 HTML，或 `paths` 为空。
- **边界（必须区分）**：数据面 401 `invalid X-API-Key` 说明只泄露契约。若写成"账号数据泄露"就是误报，务必带阳性对照。
- 前缀变体：若根路径 404，改试 `/api/openapi.json`、`/api/v1/openapi.json`、`/v3/api-docs`（Spring）、`/swagger-ui.html`。

## 5. 影响与后续发力点
1. **接口地图免费拿走**：包括未经前端暴露的管理/写端点（本例 `POST /api/v1/collect` 与 `POST /api/v1/channels`），省掉盲扫。
2. **字段模型交底**：直接知道后端存 `email / plan_type / has_previously_paid_subscription / country / device` 等画像属性，便于定向设计查询与判断响应字段含义。
3. **拿 key 后的两条路**：
   - `GET /api/v1/accounts?limit=500&offset=` 批量拖取账号画像（limit 上限 500，说明设计上就允许大页）；
   - `POST /api/v1/collect` 投毒画像库，可影响下游基于 `plan_type / has_previously_paid_subscription` 的自动审核判定。
4. **key 的常见出处**：同主机族其它子域的前端 JS bundle（先抓首页 → 枚举 `/assets/*.js`、`/static/*.js` → grep `X-API-Key` / `apiKey` / `API_KEY`），以及 Swagger UI 的 "Authorize" 预填值。取到 key 前不要用字典撞 401（无速率信息时容易触发风控）。

## 6. 常见失败原因
| 现象 | 原因 / 处置 |
|---|---|
| 全站 `/openapi.json` 404 | 规范被显式 `openapi_url=None` 关闭；改看 `/docs` `/redoc`，或从 404 体判定框架后转其它面 |
| 200 但 `content-type: text/html`、体积与首页近似 | SPA/网关兜底，不是规范；**必须解析 JSON 成功才算命中** |
| 200 但 `paths: {}` | 规范被裁剪；用 `/docs` 里的实际接口列表交叉验证 |
| 401/403 | 前置层（Caddy/Nginx basic auth、Cloudflare Access）拦住文档面；换前缀或加 UA/Referer 再试 |
| 走代理后体积/文案与直连不一致 | 代理改写导致假阴性，一律 `--noproxy '*'` 直连复测 |

## 7. 修复建议
生产环境关闭框架文档面（FastAPI：`FastAPI(docs_url=None, redoc_url=None, openapi_url=None)`），或把 `/docs`、`/openapi.json` 收敛到内网/鉴权之后；同时为每个端点显式声明 `securitySchemes`，避免规范里出现"无 security 标记"的写端点。