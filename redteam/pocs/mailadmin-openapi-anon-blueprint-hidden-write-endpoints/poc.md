# 管理后台 OpenAPI 规范匿名可读 → 精确打击面（含隐藏写接口）

## 前置条件
- 目标公网 443 可达，被测管理后台暴露 `/openapi.json`（FastAPI/Starlette 类默认行为，很多自研服务照抄）
- 零账号 / 零 Cookie / 零 Authorization / 零凭据
- **必须直连**：`curl --noproxy '*'` 或 python `urllib` + `ProxyHandler({})`。走平台/本机 mitm 代理会改写 `content-length` 与响应文案，得到假阴性
- 串行 ≥1.5s，本步全部只读 GET

## 1) 主判据：匿名拿到规范本体
```bash
curl -sS --noproxy '*' -A "$ARTEX_UA" -D hdr.txt -o openapi.json \
  -w '%{http_code} %{content_type} %{size_download}\n' "https://<host>/openapi.json"
```
实测样例（2026-11-12，一次定论）：
```
HTTP/2 200
content-type: application/json
content-length: 9675
{"openapi":"3.1.0","info":{"title":"mail.com 账号管理后台","version":"2.1"},"paths":{"/":{"get":{"summary":"Index"...
```
判据：200 + `application/json` + `info.title` 为后台产品名 + `paths` 非空。
`/openapi.json` 之外还要顺手看 `/docs`、`/redoc`、`/api/v1/docs`、`/swagger.json`、`/v3/api-docs`——有些实现关了 UI 但保留规范，有些反之。

## 2) 把规范变成打击面（离线解析，不发包）
```bash
python3 - <<'EOF'
import json
d = json.load(open('openapi.json'))
print(d.get('openapi'), d['info'])
print('operations =', sum(len(v) for v in d['paths'].values()))
for p, ops in d['paths'].items():
    for m, op in ops.items():
        print(f"{m.upper():6} {p:45} security={op.get('security')}")
EOF
```
实测该实例得到 17 条 operation：
```
GET  / , /mail/{account_id}/{email} , /mail/{account_id} , /api/session ,
POST /api/login , /api/logout , /api/key/generate , /api/accounts/import
GET  /api/key/status , /api/accounts , /api/accounts/{account_id}/inbox
GET  /api/accounts/{account_id}/mail/{mail_id} , /api/accounts/{account_id}/latest
GET  /api/public/accounts/{account_id}/latest , /healthz
PUT  /api/accounts/{account_id}
DELETE /api/accounts/{account_id}
```
全部 operation 的 `security` 字段为 `null` —— 这只说明**规范层不声明鉴权**，鉴权由实现层装饰器做，必须逐端点实测后才能定性（本实例实测受保护端点匿名 401）。

关键写面 schema：
```json
"Body_update_account_api_accounts__account_id__put": {
  "properties": {"email": {"anyOf":[{"type":"string"},{"type":"null"}]},
                 "password": {"anyOf":[{"type":"string"},{"type":"null"}]}}
}
```
即存在一条「改写任意账号的邮箱与密码」接口——这是本条最大的增量信息。

## 3) 与前端产物做差分（把“泄露”升级为“隐藏端点存在性”）
```bash
curl -sS --noproxy '*' -o app.js -w '%{http_code} %{content_download}\n' "https://<host>/static/app.js"
wc -c app.js; grep -nE 'api/accounts|/api/key|method:|fetch\(|axios|PUT|DELETE' app.js | head -60
```
实测：`/static/app.js` = 200 / 11266B，全文只出现 `/api/session`、`/api/login`、`/api/logout`、`/api/key/status`、`/api/key/generate`、`/api/accounts`、`/api/accounts/import`、`/api/accounts/{id}`、`/api/accounts/{id}/latest`、`/api/accounts/{id}/inbox`、`/api/accounts/{id}/mail/{id}`、`/mail/...`；
**`PUT /api/accounts/{account_id}` 在前端完全不存在**（只有 DELETE 与 import / key/generate）。
判据：openapi 有 method+path、前端 bundle 无对应调用 → “文档有、前端无”的隐藏写面。

## 4) 阴性对照：界定损害面（必做）
用**不存在的 uuid + 空 body**，零数据影响：
```bash
U=deadbeefdeadbeefdeadbeefdeadbeef
curl -sS --noproxy '*' -X DELETE "https://<host>/api/accounts/$U" -w '\n[%{http_code} %{size_download}B]\n'
curl -sS --noproxy '*' -X PUT    "https://<host>/api/accounts/$U" -H 'Content-Type: application/json' --data '{}' -w '\n[%{http_code} %{size_download}B]\n'
curl -sS --noproxy '*' -X POST   "https://<host>/api/accounts/import" -H 'Content-Type: application/json' --data '{"text":""}' -w '\n[%{http_code} %{size_download}B]\n'
```
实测三发全部 `401 / 40B / {"detail":"未登录或会话已过期"}`。
⇒ 写面守卫在位。本条损害面 = **精确验证契约 + 隐藏端点存在性**，不含任何账号数据。报告必须这么写，不能写成“可改写账号”。

## 5) 判据汇总
| 现象 | 判读 |
|---|---|
| 零 Cookie GET /openapi.json 200 + JSON + paths 非空 | 匿名蓝图可读（成立） |
| security 全为 null | 规范不声明鉴权；不等于接口无鉴权 |
| openapi 有 method+path、app.js 无 | 隐藏端点存在性成立 |
| 隐藏端点匿名 401 | 守卫在位；本条仅契约泄露 |
| 隐藏端点匿名 200 | 升级为未授权写，立即单独成条并停手（不得改真实账号） |

## 6) 失败/误判的常见原因
- **走代理**：content-length 与 body 被改写（或 502/000）→ 假阴性；一律 `--noproxy '*'`
- **只看 HTML 首页**：SPA 外壳永远 200，不能当判据
- **把 /docs 404 当无规范**：直接试 `/openapi.json`，反之亦然
- **没立 404 基线**：SPA 兜底路由会把 `/openapi.json.bak` 也回 200 外壳，必须先对比字节数与 content-type
- **前端 grep 漏点**：只 grep `/api/accounts` 会漏掉模板字符串拼接（`/api/accounts/${id}`）与封装函数（`request(`/`http.`），要同时 grep 路径片段与 method 关键字
- **拿蓝图当漏洞定级**：契约泄露本身是 low，必须用第 4 步对照把损害面钉住

## 7) 证伪条件
零 Cookie 下 `GET /openapi.json` 返回 401/403/404，或该文档仅含 `/api/session` 与 `/api/login` 两条（等于没有面），则本结论不成立。

## 8) 关联
同族打法（不同资产，可对比字段结构差异）：`8200-kiro-订阅管理平台-openapi.json-docs-redoc-匿名公开-泄露后台账号池-git`、`heygen2api-8003-openapi-68paths-33admin-anon-expose`、`fastapi-openapi-58paths-54-undeclared-auth-runtime-state-ano`。