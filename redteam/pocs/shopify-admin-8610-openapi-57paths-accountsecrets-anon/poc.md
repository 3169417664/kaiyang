# shopify-admin（uvicorn/FastAPI :8610）匿名暴露 OpenAPI / Swagger / 管理前端静态资源

## 一、结论

一套 `shopify-admin` 管理面（uvicorn/FastAPI，HTTP 明文高位端口）在**零 Cookie / 零 Authorization** 下即可读取：

1. `/openapi.json`：`200` / `application/json` / `86100 B`，`openapi 3.1.0`，`info.title=shopify-admin`，`info.version=0.2.0`，共 **57 条 path**；
2. `/docs`：`200` / `1012 B` 的 Swagger UI（内部 `url:'/openapi.json'`）；
3. 管理前端静态资源：`/ui/js/app.js`、`/ui/js/api.js`、`/ui/style.css` 均匿名 `200`；`api.js` 明文给出 `TOKEN_KEY='shopify_admin_token'`、`Authorization: Bearer ${t}`、`credentials:'include'`。

文档 schema 直接暴露凭据字段名：`AccountSecrets` 含 `password` / `mailbox_password` / `graph_client_id` / `graph_refresh_token` / `admin_url` / `shop_url` / `proxy_url`；`MailboxCreate` 必填 `email` + `password` + `client_id` + `refresh_token`。路由清单里可直接点名 `/api/accounts/{id}/inbox`、`/api/mailboxes/{id}/inbox`、`/api/kyc/import-file`、`/api/auth/admins/{id}/reset-password`。

**边界**：53/57 条业务路由匿名访问返回 `401 {"detail":"missing token"}`，数据面鉴权正常；本条只定「文档 + 管理前端静态资源未收口」的信息泄露，不等于后台/数据可读。

## 二、前置条件

- 目标 HTTP 明文高位端口可达；
- 零账号 / 零 Cookie / 零 Authorization；
- `curl 8.x`；必须 `--noproxy '*'` 直连（平台 mitm 代理可能改写响应体/截断，造成体积与 md5 对比失真）。

## 三、复现步骤

### 1) 主判据：OpenAPI 匿名可读

```bash
T='http://<host>:8610'
curl -sS --noproxy '*' -D hdr.txt -o openapi.json \
     -w '%{http_code} %{content_type} %{size_download}\n' "$T/openapi.json"
python3 - <<'PY'
import json
d=json.load(open('openapi.json'))
print(d['openapi'], d['info']['title'], d['info']['version'], len(d['paths']))
PY
```

判据：`200` + `application/json` + 体积约 86 KB + `openapi=3.1.0` + `info.title=shopify-admin` + `paths` 约 57 条。

### 2) Swagger UI 与前端静态资源

```bash
for p in /docs /ui/js/app.js /ui/js/api.js /ui/style.css; do
  curl -sS --noproxy '*' -o /dev/null -w "$p %{http_code} %{size_download}\n" "$T$p"
done
curl -sS --noproxy '*' "$T/ui/js/api.js" | grep -nE "TOKEN_KEY|Authorization|credentials"
```

判据：`/docs` 200 且体积约 1 KB；`/ui/js/api.js` 200 且含 `TOKEN_KEY='shopify_admin_token'`、`Authorization: Bearer ${t}`、`credentials:'include'`。静态文件名/哈希随构建变化，以首页 HTML 的 `<script src>` 现取为准。

### 3) schema 里的凭据字段（价值判据）

```bash
python3 - <<'PY'
import json
d=json.load(open('openapi.json'))
for name in ('AccountSecrets','MailboxCreate'):
    s=d.get('components',{}).get('schemas',{}).get(name,{})
    print(name, sorted(s.get('properties',{}).keys()), s.get('required'))
PY
```

判据：`AccountSecrets` 出现 `password/mailbox_password/graph_client_id/graph_refresh_token/admin_url/shop_url/proxy_url` 等字段；`MailboxCreate.required` 含 `email/password/client_id/refresh_token`。

### 4) 阴性对照：数据面必须仍是 401

```bash
python3 - <<'PY'
import json,subprocess
d=json.load(open('openapi.json'))
for p in list(d['paths']):
    code=subprocess.run(['curl','-sS','--noproxy','*','-o','/dev/null','-w','%{http_code}',
                         f'http://<host>:8610{p}'],capture_output=True,text=True).stdout
    print(code,p)
PY
```

期望：53/57 返回 `401`，body 为 `{"detail":"missing token"}`（约 29 B）。若任一业务路由返回 200 业务 JSON，则升级为未授权数据访问，**不是本条**，需另立条目。

## 四、判据清单

1. `/openapi.json` 200 / `application/json` / ~86 KB / 57 paths / `info.title=shopify-admin`；
2. `/docs` 200（Swagger UI，`url:'/openapi.json'`）；
3. `/ui/js/api.js` 200 且含 `TOKEN_KEY='shopify_admin_token'` 与 Bearer 头模板；
4. `AccountSecrets` 暴露口令/邮箱口令/Graph refresh token 字段名；
5. 53/57 业务路由 401 `missing token`（阴性对照成立，证明只是文档面泄露）。

## 五、常见失败原因

- **打错端口**：同一主机上还有多个不同产品的高位端口（:8003/:8100/:8200/:8788/:8789/:38003 等），每个端口的 OpenAPI 体积、title、路由数都不同；必须以 `info.title` 与体积双重确认，不要跨端口套用结论。
- **走 mitm 代理**：响应会被改写/加壳，`content-length` 与 md5 对不上；统一 `--noproxy '*'`。
- **把 SPA fallback 当命中**：`/docs` 或 `/ui/*` 若返回首页 HTML（`text/html`）而非 JS/CSS，说明路径不存在或构建已变；判 `Content-Type` 与体积，不只看 200。
- **`/openapi.json` 被缓存**：CDN/反代可能缓存旧文档；加随机 query 或看 `Date`/`Age` 复核。
- **只报「文档 200」**：必须继续提取 schema 字段与路由清单，并做 401 阴性对照，否则无法区分「文档泄露」与「后台沦陷」。

## 六、影响边界

坐实：匿名读取 API 文档、Swagger UI、管理前端 bundle，获得完整路由蓝图与凭据字段名（为后续口令/凭据面测试提供精确字典）。
不坐实：未取得任何账号、未读取任何业务数据、未调用任何写接口。