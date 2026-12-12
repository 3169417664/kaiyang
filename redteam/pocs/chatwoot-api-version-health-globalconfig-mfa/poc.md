# Chatwoot 未认证 /api 版本泄露 + 首页 globalConfig 部署指纹

## 一句话结论

Chatwoot 实例的 `GET /api` 无需任何凭据即可返回精确版本号与队列/数据服务健康状态；首页内联 `window.globalConfig` / `window.chatwootConfig` 同时泄露 `APP_VERSION`、`GIT_SHA`、`DEPLOYMENT_ENV`、`IS_ENTERPRISE`、`isMfaEnabled=false`、`signupEnabled=false`、`allowedLoginMethods` 与 `VAPID_PUBLIC_KEY`。可直接用于精准匹配该版本的 Nday，并判断「一旦拿到任一坐席口令即可直接登录，无二次因子」。

## 前置条件

- 目标是 Chatwoot（Rails）实例，公网可达；零账号、零 Cookie、零 Token。
- `curl` 必须 `--noproxy '*'` 直连（平台/本机代理可能改写响应或造成假阴性）。
- 带桌面 Chrome UA；目标可能挂在 Cloudflare/nginx 之后，注意区分边缘 404 与 Rails 404。

## 步骤

### S1 主判据：未认证读 /api

```bash
H='https://<CHATWOOT_HOST>'
curl -sS -k --noproxy '*' -D - "$H/api"
```

命中形态：

```http
HTTP/1.1 200 OK
Content-Type: application/json; charset=utf-8
Content-Length: 97

{"version":"4.19.1","timestamp":"2026-11-12 00:51:14","queue_services":"ok","data_services":"ok"}
```

判据：`200` + `application/json` + JSON 内同时含 `version`、`timestamp`、`queue_services`、`data_services` 四个键。`queue_services`/`data_services` 的值（`ok`/`down`）还能反映 Sidekiq/Redis/DB 健康状态。

### S2 首页内联配置

```bash
curl -sS -k --noproxy '*' "$H/" -o index.html
grep -oE 'APP_VERSION[^,]{0,40}|GIT_SHA[^,]{0,70}|DEPLOYMENT_ENV[^,]{0,40}|IS_ENTERPRISE[^,]{0,20}|ENABLE_ACCOUNT_SIGNUP[^,]{0,20}' index.html
grep -oE "isMfaEnabled[:=][^,}]{0,20}|signupEnabled[:=][^,}]{0,20}|allowedLoginMethods[^]]{0,100}" index.html
grep -oE 'VAPID_PUBLIC_KEY[^,}]{0,120}' index.html
```

重点字段：

| 字段 | 用途 |
|---|---|
| `APP_VERSION` / `GIT_SHA` | 精确版本 + 构建指纹，匹配 Nday 与确认部署 |
| `DEPLOYMENT_ENV` / `IS_ENTERPRISE` | self-hosted / 企业版判断 |
| `isMfaEnabled` | `false` = 坐席登录无二次因子 |
| `signupEnabled` / `ENABLE_ACCOUNT_SIGNUP` | 是否允许自助注册 |
| `allowedLoginMethods` | 可用的登录方式（如仅 email / google_oauth） |
| `VAPID_PUBLIC_KEY` | Web Push 公钥，属部署指纹 |

### S3 阴性对照（排除软 404 / 通配 200）

```bash
curl -sS -k --noproxy '*' -o /dev/null -w 'random=%{http_code}/%{size_download}\n' "$H/zzq$(date +%s)xx"
curl -sS -k --noproxy '*' -o /dev/null -w 'profile=%{http_code}/%{size_download}\n' "$H/api/v1/profile"
```

期望：随机路径 `404`（HTML，nginx/Rails 层）；无 token 的 `/api/v1/profile` → `401`（JSON）。若随机路径也 200，说明是 SPA/软 404，`/api` 的 200 不能直接采信。

## 版本对照与利用方向

拿到精确版本后按官方安全公告逐条比对（示例，按实际公告核对）：

- CVE-2026-63765：< 4.16（direct uploads 鉴权绕过）
- CVE-2026-44706：< 4.11.2（会话/联系人过滤 SQL 注入）
- CVE-2026-44707：< 4.13
- CVE-2026-115725：< 4.17

若版本高于全部修复线（本例 4.19.1），应明确「该批 Nday 已修复」，不要硬打；继续找该版本之后的新公告或配置面问题。`isMfaEnabled=false` 时，一旦通过弱口令/复用口令拿到任一坐席账号，即可直接登录，无需 TOTP。

## 失败时的常见原因

| 现象 | 原因 / 处置 |
|---|---|
| /api 返回 404 HTML | 目标不是 Chatwoot，或 `/api` 被反代拦截；先看首页是否有 `chatwootConfig` |
| /api 返回 401/403 | 该实例给 /api 加了额外鉴权（少见），本条不成立 |
| 首页无 globalConfig | 可能被 CSP/反代剥离，或不是标准 Chatwoot 前端；只按 /api 版本定性 |
| 随机路径也 200 | 软 404/SPA 兜底，需换一个已知不存在的深层路径做对照 |
| 连接被重置/000 | 走了代理，改 `--noproxy '*'` 直连 |

## 影响与边界

- 单独看是 low：仅版本与部署指纹泄露，不直接读业务数据。
- 真实价值：① 精确版本 → 快速排除已修复 Nday、锁定可用攻击面；② `isMfaEnabled=false` + `allowedLoginMethods` → 一旦口令泄露即可直接接管坐席；③ `queue_services`/`data_services` 可判断后台异步链路健康度，辅助选择利用窗口。
- 不要仅凭版本号就断言存在某 CVE；必须按官方修复版本区间逐条核对，并对候选 CVE 做单独可达性验证。