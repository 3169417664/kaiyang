# FastAPI 工具站：OpenAPI 匿名暴露 + 54/58 路由漏挂鉴权

## 一、形态
`http://<target>:8790` 是一套自研「OpenAI Pay Long Link」v0.1.0（FastAPI + uvicorn）。
`GET /openapi.json` 匿名 200 / 36,709B，`openapi: 3.1.0`，`paths` 共 **58** 条。

```json
{"openapi":"3.1.0",
 "info":{"title":"OpenAI Pay Long Link","version":"0.1.0"},
 "paths":{ /* 58 条 */ },
 "components":{"securitySchemes":{"HTTPBasic":{"type":"http","scheme":"basic"}}}}
```

**关键差分**：`securitySchemes` 只声明 HTTPBasic，且仅 4 条路径挂 `security`：
`/admin`、`/api/admin/cdks`、`/api/pluu-raw/captures`、`/api/pluu-raw/jobs`。
其余 **54 条 security 为空**，实测匿名 200 且返回真实业务/运行态 JSON。

## 二、匿名可读面（实测清单）
| 路径 | 实测 | 内容 |
|---|---|---|
| `/api/pluu-raw/load` | 200 / 6,163B / 78 字段 | worker_count=12、job_max_parallel=12、channel_max=32、proxy_pair_capacity=520、checkout_proxy_count=520、provider_proxy_count=520、lifetime_code_success=853、lifetime_code_failed=1147、lifetime_token_attempted=2000、lifetime_success_rate=42.6、effective_success_rate=58.0、proxy_attempt_total=6746（成功 1512 / 失败 5234 = 22.4%）、proxy_pair_total=4296（21.4%） |
| `/api/pluu-raw/success-rate` | 200 / 5,078B | 成功率时序 |
| `/api/proxy-success-rates` | 200 / 25,004B | **逐代理台账**（含代理串与成功/失败计数） |
| `/api/logs?after=0` | 200 / 35B | `{"ok":true,"events":[],"last_id":0}`（运行日志读取口） |
| `/api/user/links` | 200 | 提链记录（当前空） |
| `/api/user/session` | 200 / 104B | `{"ok":true,"authenticated":false,"role":"cdk","mode":"cdk"}`（登录态/角色探针） |
| `/api/user/me` | 200 | 同上族 |
| `/api/flow-check` | 200 / 2,281B | billing_country=DE、currency=EUR、payment_locale=de、link_type=hosted、request_engine=requests |

## 三、正面对照（证明是逐路由漏挂）
```http
GET /admin            → 401 / 37B  {"detail":"Admin login is required."}
GET /api/admin/cdks   → 401 / 37B  {"detail":"Admin login is required."}
```
⇒ 同一服务内「4 条有鉴权 + 54 条无鉴权」，不是全站无鉴权，而是逐路由漏挂。

## 四、复现步骤
```bash
H=http://<target>:8790
curl -sS --noproxy '*' -o openapi.json -w '%{http_code} %{size_download}\n' "$H/openapi.json"
python3 -c "
import json;d=json.load(open('openapi.json'));p=d['paths']
print(len(p), list(d['components']['securitySchemes']))
print([k for k,v in p.items() if any('security' in o for o in v.values() if isinstance(o,dict))])"
# 期望：58 ['HTTPBasic'] 以及只有 4 个路径在列表里

curl -sS --noproxy '*' -w '\n[%{http_code} %{size_download}B]\n' "$H/api/pluu-raw/load"
curl -sS --noproxy '*' -w '\n[%{http_code} %{size_download}B]\n' "$H/api/logs?after=0"
curl -sS --noproxy '*' -w '\n[%{http_code} %{size_download}B]\n' "$H/api/user/session"
curl -sS --noproxy '*' -o /dev/null -w '/admin %{http_code}\n' "$H/admin"          # 对照 401
```

## 五、失败常见原因
- `/openapi.json` 404 → 未开 docs，试 `/api/openapi.json`、`/v1/openapi.json`、`/docs`、`/redoc`
- 所有路径都 401 → 不是本条；判据必须是"文档可读 + 部分路由匿名 200 + 管理面 401"三态差分
- 只拿到静态 openapi、没有运行态 → 降级 info-leak low，不可按"匿名读业务数据"定级
- 走代理得到 403/空包/被改写 → `--noproxy '*'`；平台代理需 Basic 时裸 `--proxy` 会 407
- 端口不对 → 同宿主高位端口族常见 8001/8002/8003/8100/8200/8610/8788/8790/8792/38003

## 六、影响与定级
- 泄露：上游代理池规模与逐代理成功率、任务并发配置、累计发码/发 token 成功失败数、提链记录口、CDK 角色/模式、支付区域与引擎配置
- 不直接给凭据、不给会话、不能登录；故定 low
- 与同站 `GET /default-proxies.json`（匿名回吐 200 组代理账号明文口令，见另条）叠加后，运行态指标可用于挑选可用代理池 → 影响可上调 medium

## 七、修复建议
1. `app = FastAPI(openapi_url=None)` 或对 `/openapi.json`、`/docs`、`/redoc` 加鉴权
2. 每条路由显式挂依赖（`Depends(require_admin)`），不要依赖"默认安全"的假设
3. 运行态指标与逐代理台账移到管理面，且响应做字段裁剪（不要回吐完整代理 URI）
4. 用启动时自检/CI 断言：`securitySchemes` 声明的方案必须覆盖全部非公开路径