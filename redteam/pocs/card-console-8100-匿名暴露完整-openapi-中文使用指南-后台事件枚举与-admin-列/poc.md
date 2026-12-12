# Card Console（:8100）匿名暴露 OpenAPI / 使用指南 / 后台事件枚举 —— 文档与静态资源未收口

## 前置条件
- 目标 HTTP 明文端口（本例 `:8100`）可达；**零 Cookie / 零 Authorization / 零会话**。
- 只发 GET，无任何写操作。
- 必须直连：`curl --noproxy '*'`（平台 mitm 代理会改写/截断响应，或命中缓存造成假阴性）。
- 同一主机上的数据面与文档面是**两套独立策略**，必须分开测，不能因为数据面 401 就收手。

## Step 0 指纹（先确认打对了应用）
```bash
H=http://<host>:8100
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$H/login"
curl -sS --noproxy '*' "$H/api/v1/docs" | head -c 300
```
- `GET /login` → 200，登录表单；失败 POST 恒定 `200 / 3099B / 含「用户名或密码错误」`（该口的认证面另见 kb#27703）。
- `GET /api/v1/docs` → 200，`<title>Card Console · User API</title>`。

## Step 1 OpenAPI 全量匿名可读（主判据，一发定论）
```bash
curl -sS --noproxy '*' -D hdr.txt -o openapi.json -w '%{http_code} %{content_type} %{size_download}\n' \
  "$H/api/v1/openapi.json"
python3 - <<'EOF'
import json
d=json.load(open('openapi.json'))
print(d['openapi'], d['info']['title'], d['info']['version'])
print('paths:', len(d['paths']), list(d['paths']))
print('schemes:', list(d.get('components',{}).get('securitySchemes',{})))
EOF
```
**判据（实测口径）**
- `200` / `application/json` / 约 **44,527 B**。
- `openapi: 3.1.0`，`info.title = "Card Console · User API"`。
- `paths` 恰 **6 条**：`POST /api/v1/cards/allocate`、`POST /api/v1/cards/{card_id}/cancel`、`GET /api/v1/cards`、`GET /api/v1/cards/{card_id}`、`GET /api/v1/account`、`GET /api/v1/businesses`。
- `securitySchemes` 同时声明 **HTTPBearer** 与 header **X-API-Key**。
- 价值：完整请求/响应 schema、参数名、错误码、鉴权头形态全量落地，可直接用于构造后续请求（不必再猜字段）。

## Step 2 中文使用指南（业务性质 + 凭据机制泄露）
```bash
curl -sS --noproxy '*' -o docs_api.html -w '%{http_code} %{size_download}\n' "$H/docs/api"
grep -nE 'Base URL|API Key|pan|cvv|exp|BIN|max_batch|rate_limit' docs_api.html | head -40
```
**判据（实测口径）**：`200` / 约 **20,379 B**，页面逐项包含
- Base URL 明文写死目标业务域名（把端口、域名与"虚拟卡 PAN/CVV/exp 售卖平台"这一业务性质公开绑定）；
- 认证说明：个人账户页可"重新生成 API Key"，一次性返回 **64 位 hex**；
- **开卡响应样例直接给出 `pan` / `cvv` / `exp` 明文字段名与示例值**（`"pan":"4513123456781234","cvv":"123","exp":"12/28"` 之类）；
- 业务枚举样例、BIN 前缀 4513（Netspend）、`max_batch_allocate` 默认 20、每账号卡上限 6 张；
- 完整错误码表与 `rate_limit_per_minute` 限流说明；
- 甚至写明 `/api/v1/cards/{id}/cancel` 越权返回 404 而非 403 的设计。

辅助：`GET /api/v1/docs` → 200（Swagger UI 壳页，约 949B）。

## Step 3 前端静态 JS：后台事件枚举 + admin 列表页清单
```bash
for f in _event_kind_map.js _filter_bar.js _bin_select.js; do
  curl -sS --noproxy '*' -o "$f" -w "$f %{http_code} %{size_download}\n" "$H/static/$f"
done
grep -oE '[a-z_]+: *"[^"]+"' _event_kind_map.js | head -60
```
**判据（实测口径）**
- `_event_kind_map.js` → 200 / 约 **2,784 B**，含 **40+ 事件类型**键值对，直接交底后台全部敏感操作：
  `reveal_card_pan`（管理员查看卡号）、`reveal_card_pan_by_owner`（用户查看卡号）、`reveal_email_credentials`（查看邮箱凭据/审计）、`reveal_credentials`、`admin_reset_password`、`admin_user_freeze` / `unfreeze`、`balance_adjust`（管理员调整余额）、`card_open_by_admin`、`card_cancelled_by_admin`、`email_pool_imported`、`email_bound_to_account`、`bulk_email_action`、`account_supported_bins_updated` 等。
- `_filter_bar.js` → 200 / 约 **4,679 B**，注释明写 `Used by 6 admin list pages (users / accounts / cards / emails / events / businesses)`，并给出 htmx 局部端点拼装规则与 `status/q/from/to` 参数名。
- `_bin_select.js` → 200 / 约 **1,865 B**，注释指向 `/admin/api/cards/bin-histogram`，BIN 校验正则 `^[0-9]{4,8}$`。

⇒ 等价于免费拿到一份"后台功能清单 + 后台路由字典"，是后续弱凭据/越权/参数猜测的精确输入。

## Step 4 鉴权对照（必做，决定定级）
```bash
for p in /api/v1/businesses /api/v1/account /api/v1/cards; do
  curl -sS --noproxy '*' -o /dev/null -w "$p %{http_code} %{size_download}\n" "$H$p"
done
for p in /admin /admin/users /admin/accounts /admin/cards /admin/emails /admin/events /admin/businesses /admin/api/cards/bin-histogram; do
  curl -sS --noproxy '*' -o /dev/null -w "$p %{http_code} %{size_download}\n" "$H$p"
done
```
**判据（实测口径）**
- `/api/v1/businesses`、`/api/v1/account`、`/api/v1/cards` → 全 **401 / 81 B**，`{"detail":{"code":"authentication_required","message":"..."}}`；
- 带 `Authorization: Bearer x` → 401，`invalid jwt`；
- `/admin` 及 6 个 admin 列表页、`/admin/api/cards/bin-histogram` → 全 **401 / 22 B**，`{"detail":"未登录"}`。

⇒ 证明是「**文档与静态资源未收口**」，不是「全站无鉴权」。只把文档面算作 info-leak，不得把 401 数据面写成未授权。

## 影响与定级
- **low**：无数据面直读（全部 401），但完整泄露 API 契约、业务性质（虚拟卡 PAN/CVV 售卖）、鉴权头机制、后台全部敏感事件类型、6 个 admin 列表页与 bin-histogram 端点。
- 真实危害在"侦察放大"：后续对 `:8100` 的弱凭据、越权、参数枚举都可基于这份契约精确构造，不必盲扫。

## 证伪条件
- `/api/v1/openapi.json` 或 `/docs/api` 返回 401/403；
- 页面不含 `pan` / `cvv` / `exp` 字段样例与业务域名；
- 只有 `/api/v1/docs`（Swagger UI 壳）200 而 `openapi.json` 404/401 → 只是 UI 残留，降级为低价值指纹，不按本条算。

## 常见失败原因
1. **走了代理** —— 返回 000/被改写/被缓存；必须 `--noproxy '*'` 直连。
2. 用 HTTPS 打该端口 —— 该口是 HTTP 明文，TLS 直接失败。
3. 只打 `/` 或 `/docs` 就下结论 —— 首页可能是登录页；主判据是 `/api/v1/openapi.json`。
4. 看到 `/api/v1/*` 401 就判定"没洞" —— 文档面（`/api/v1/openapi.json`、`/docs/api`、`/static/*.js`）与数据面鉴权是两条独立策略，必须分开测。
5. 通过浏览器 SPA 路由访问静态 JS，被前端 fallback 成 404 页 —— 直接 curl 原始路径取字节。
6. 只测 Swagger UI 是否渲染，不解析 `openapi.json` 的 paths/securitySchemes —— 会漏掉最关键的契约证据。

## 请求预算
本结论只需约 **10 发 GET**（3 个文档页 + 3 个 JS + 4 个 401 对照）。该入口的弱口令矩阵已在 kb#27703 跑过（30 组全阴），不要在本入口重复投递；单入口累计请求需控制在 ≤50 发。

## 关联
- 同主机 `:8200` 与 `:8100` 是不同产品/不同实现，OpenAPI 判据（体积、title、path 数）不可互抄。
- 同入口的登录认证防护缺失（admin 用户名时间侧信道 + 零限速）见 kb#27703。