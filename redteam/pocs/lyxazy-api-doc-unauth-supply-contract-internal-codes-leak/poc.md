# 供货方 /api-doc 零鉴权：整份下游接入契约 + 内部渠道编码 + 风控阈值泄露

## 1. 前置条件
- 目标是对下游发货/供货的直充 API 服务（本站即供货方，下游接入方拿 `X-API-Key` 调 `/api/*`），通常 Cloudflare 前置。
- 无需任何账号、Cookie、X-API-Key、CSRF token；只要能访问该域名。
- **必须直连**：`curl --noproxy '*'`（平台 mitm 代理对这类域常不可用，会得到 TLS EOF/000 假阴性），并清空代理环境变量。
- 文档路径常见变体：`/api-doc`、`/api-doc.html`、`/apidoc`、`/docs`、`/workbench-*-api.html`。先打 `/api-doc`，命中后再从正文里找它自己点名的其它文档文件。

## 2. 复现命令
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
B='https://<TARGET_HOST>'

# ① 主判据：零凭据直接取文档，落盘并记状态码/体积
env -u https_proxy -u http_proxy -u all_proxy -u HTTPS_PROXY -u HTTP_PROXY -u ALL_PROXY \
  curl -sS -k -4 --noproxy '*' -A "$UA" "$B/api-doc" -o apidoc.html \
  -w 'HTTP=%{http_code} TYPE=%{content_type} SIZE=%{size_download}\n'
wc -c apidoc.html

# ② 逐项确认泄露内容（有命中即证明不是空壳页）
grep -oE 'X-API-Key: sk-[a-z]*'        apidoc.html | head
grep -oE 'sk- \+ [0-9]+ 位十六进制'      apidoc.html | head
grep -oE '(ios_channel_[a-z]|ios_billed|plus_trial|google_[abc]|plus_yearly|claude_channel_[ab]|claude_max[0-9]+x)' apidoc.html | sort -u
grep -oE '(PLUSYEARSPECIAL-|PRO5SPECIAL-|PRO20SPECIAL-|PH-|PHG-|PH5-|PH20-|K12-|XP-|M6-|M12-|M24-)' apidoc.html | sort -u
grep -oE '[0-9]+ 分钟[^<]{0,40}(次/IP|次/Key|次/job_id|次慢请求)' apidoc.html | head
grep -oE '/(api/team|api/shop)/ph-pro20x/continue-session|workbench-[a-z0-9-]+\.html' apidoc.html | sort -u

# ③ 必做阴性对照：证明站内其它接口仍要登录（排除「全站无鉴权」误判）
curl -sS -k -4 --noproxy '*' -c cj.txt "$B/api/auth/csrf" -o csrf.json
CSRF=$(grep -oE '"csrfToken":"[^"]+' csrf.json | cut -d'"' -f4)
curl -sS -k -4 --noproxy '*' -b cj.txt -H "X-CSRF-Token: $CSRF" \
  -H 'Content-Type: application/json' \
  -d '{"query":"PH-TEST-0000-0000","cardKey":"PH-TEST-0000-0000"}' \
  "$B/api/query" -w '\nHTTP=%{http_code} SIZE=%{size_download}\n'
# 期望：401 {"code":"AUTH_REQUIRED","error":"请先登录"}（无 X-API-Key 的业务接口一律 401）
curl -sS -k -4 --noproxy '*' -o /dev/null -w 'products=%{http_code}\n'    "$B/api/shop/products"
curl -sS -k -4 --noproxy '*' -o /dev/null -w 'upstream=%{http_code}\n'    "$B/api/upstream-status"
curl -sS -k -4 --noproxy '*' -o /dev/null -w 'rtstatus=%{http_code}\n'    "$B/api/chatgpt-rt/status"
```

## 3. 判据（三条同时成立）
1. **HTTP 200 + `text/html` + 数十 KB 正文**，且标题/首行是「API 对接文档」类字样 —— 而不是 401/403、不是 CF 质询页、不是 SPA 空壳。
2. 正文可 grep 出**至少三类**结构性内容：鉴权模型（`X-API-Key: sk-...`、Key 格式、scope 名）、接口契约（路径 + 方法 + 请求/响应字段）、内部枚举（渠道编码、上游内部标识、卡前缀）。
3. **对照组成立**：同站业务接口（`/api/query`、`/api/shop/products` 等）零凭据仍回 401 统一错误体 ⇒ 是单文件豁免，不是整站鉴权失效。

## 4. 泄露内容怎么用（后续链路衔接）
- **鉴权模型**：`X-API-Key: sk-` + 32 位十六进制 + scope（如 `cards:redeem`）→ 说明 Key 可枚举/可爆破的格式边界，也说明缺失 Key 时哪些接口会被 401 挡。
- **接口契约全量**：`POST /api/jobs`、`/api/plus/jobs`、`/api/claude/jobs`、`/api/grok/jobs`、`/api/x-gift/jobs`；查询面 `GET /api/{jobs,plus/jobs,claude/jobs,grok/jobs,x-gift/jobs}/{job_id}`、`?card_key=`、`/api/jobs/by-email?email=`；账号面 `GET /api/balance`、`GET /api/queue`。文档点名「本站即供货方，勿猜测未列出路径」——即这份清单就是完整攻击面，无需再字典爆破。
- **Key 有效性自检点**：`/api/balance` 与 `/api/plus/jobs/by-card-key`——拿到任意 `sk-` Key 后先打这两个确认有效性与权限。
- **兑换凭证枚举依据**：文档给出 20+ 卡前缀（`PH-`/`PHG-`/`PH5-`/`PH20-`/`K12-`/`XP-`/`M6-`/`M12-`/`M24-` 及 `PLUSYEARSPECIAL-`/`PRO5SPECIAL-`/`PRO20SPECIAL-`），把「盲猜兑换码」变成「按前缀定向构造」；门户侧 `/api/team/ph-keys/batch-lookup`、`/api/query` 是批量校验点（实测后者 401，需登录态）。
- **内部渠道/上游编码**：`ios_channel_a/b/c`、`ios_billed`、`plus_trial`、`google/google_b/google_c`、`plus_yearly`、`claude_channel_a/b`、`claude_max5x/max20x`；上游内部标识 `plusyear_special`、`pro5x_special`、`pro20x_special`、`chatgptgoplan`、`agent9527`、`ogp` → 可用于推断供货路由、对账口径与上游归属。
- **风控阈值（决定探测节奏）**：来源 IP 状态查询 ~30/min、单 Key ~60、单 job_id ~12、订单查询 ~60；**10 分钟内约 450+ 次/IP job 轮询、60+ 次慢请求、120+ 次无视 429 ⇒ 403 + `IP_BANNED`**。这是后续做枚举时的硬上限，先按 3s+/req 串行。
- **未公开门户路径**：`POST /api/team/ph-pro20x/continue-session`、`POST /api/shop/ph-pro20x/continue-session`，以及另一份 `workbench-ph-byo-api.html`（卡付协议文档）——文档未展开，但给出了确定入口。

## 5. 失败时的常见原因
| 现象 | 原因 | 处置 |
|---|---|---|
| `HTTP=000` / TLS EOF / 证书错 | 走了本机或平台代理 | 清空 `*_proxy` 环境变量并加 `--noproxy '*'`；必要时 `-4` 强制 IPv4 |
| 401/403 且带 CF 质询页 HTML | 路径不存在被 CF 兜底，或该站已加鉴权 | 先试 `/api-doc.html`、`/apidoc`、`/docs`；再确认是否返回 CF `cf-mitigated` 头 |
| 200 但只有几百字节 / SPA 空壳 | 打到了前端路由 fallback | 比对 `content-type` 与体积；真文档是数十 KB 的静态 HTML |
| 200 但正文是登录页 | 该文档已挪到登录后 | 放弃该文件，转其点名的 `workbench-*.html` 或前端 chunk 里的文档链接 |
| 只泄接口名、无字段契约 | 打到了简版/对外版 | 找 `/api-doc` 的 `?full=1`、`/api-doc/internal` 或另一份 workbench 文档 |
| 拿不到 Key 就想直接打 `/api/*` | 这些接口确实要 `X-API-Key`/登录 | 本条只交付「暴露面清单」，不要把它当鉴权绕过；后续另找 Key 泄露/弱 Key 面 |

## 6. 边界
- 泄露物**不含任何有效 `sk-` Key、兑换凭证或 Session**（文中 `sk-xxxxxxxx...` 是占位符），因此严重度只能是 **low**；价值在于把攻击面从「猜」变成「清单」。
- 这是**信息暴露**，不是鉴权绕过。不要把 `/api-doc` 的 200 当成「站内接口可匿名调用」——对照组的 401 就是边界证据。
- 证伪条件：若携带有效 `sk-` Key 才返回正文、无 Key 返回 401/403，则本结论不成立（实测无 Key 直接 200 全文，证伪条件不触发）。