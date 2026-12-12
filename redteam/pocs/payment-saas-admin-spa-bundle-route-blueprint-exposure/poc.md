# 支付资格校验/收银台 SaaS：运营后台 SPA 与 /_admin/v1 管理接口蓝图匿名暴露

## 一、结论

同一套「支付资格校验与收银台 API」后端同时监听两个高位端口：

- `<TARGET>:8788`：Express 直出（`X-Powered-By: Express`，无 `Server` 头）；
- `<TARGET>:8789`：nginx/1.31.x 前置的同一应用（静态目录为更旧构建，JSON 数据面与 8788 逐字节相同）。

两个端口都**无需任何凭据**即可读取：

1. 运营后台 SPA 壳 `/_admin/`（200，`<title>…运营后台</title>`，`meta robots noindex,nofollow`）；
2. 管理端 JS bundle `/_admin/assets/index-<hash>.js`（200，约 440 KB），明文列出 **40+ 条 `/_admin/v1/**` 管理接口路径**、会话票据存 `sessionStorage`、写方法（POST/PUT/PATCH/DELETE）需双提交 CSRF（Cookie 名 `cnc_admin_csrf`）；
3. 匿名运行态/业务 JSON：`/readyz`（`db=true redis=true`）、`/healthz`（`uptimeMs`）、`/api/v2/channels`（全量支付渠道 `name/version/featureKey/capabilities`）、`/api/v1/stats`（按日/按时订单统计）、`/metrics`（Prometheus nodejs_*/process_*）。

**边界**：`/_admin/v1/**` 数据层正确返回 `401 {"ok":false,"reason":"unauthorized","message":"admin session required"}`，未取得任何后台数据 → 属「蓝图/前端未收口」的信息泄露，不是后台沦陷。

## 二、前置条件

- 目标高位端口公网可达（8788 / 8789）；
- 零账号 / 零 Cookie / 零 Authorization；
- curl 8.x 或任意 HTTP 客户端；必须 `--noproxy '*'` 直连（走本地或平台 mitm 代理会改写响应/造成假阴性）；
- 全程只读 GET；不要对 `/api/auth/*`、`/_admin/v1/auth/*` 做口令尝试（本条不涉及口令面）。

## 三、复现步骤

### 1) 两端口同实例指纹

```bash
T=<TARGET>   # IP 或域名
curl -sS --noproxy '*' -D - "http://$T:8788/" -o p8788.html
curl -sS --noproxy '*' -D - "http://$T:8789/" -o p8789.html
wc -c p8788.html p8789.html
```

判据：

- `:8788` → `HTTP 200`，响应头 `X-Powered-By: Express`，无 `Server`；
- `:8789` → `HTTP 200`，`Server: nginx/1.31.x`；
- 两侧 body 字节数一致（同模板站点常见 ~1 KB 的单页 HTML）。

### 2) 后台 SPA 壳匿名可读

```bash
curl -sS --noproxy '*' -D hdr.txt "http://$T:8788/_admin/" -o admin.html
grep -oE '/_admin/assets/[A-Za-z0-9._-]+\.js' admin.html | sort -u
```

判据：

- `HTTP 200`、`Content-Type: text/html`、body 含 `<title>…运营后台</title>`；
- body 含 `meta name="robots" content="noindex,nofollow"`（只是爬虫提示，**不是访问控制**）；
- 能从 HTML 直接取到 `/_admin/assets/index-<hash>.js`。哈希随构建变化，不要写死。

### 3) 拉管理端 bundle 并提取路由蓝图

```bash
JS=$(grep -oE '/_admin/assets/[A-Za-z0-9._-]+\.js' admin.html | head -1)
curl -sS --noproxy '*' -D jshdr.txt "http://$T:8788$JS" -o admin.js
wc -c admin.js
grep -oE '/_admin/v1[a-zA-Z0-9/_:.-]*' admin.js | sort -u
grep -oE '"/[a-z0-9-]+(/[a-z0-9-]+)*"' admin.js | sort -u
grep -oE 'cnc_admin_csrf|sessionStorage|X-CSRF[^"]*' admin.js | sort -u
```

判据：

- `HTTP 200`、`Content-Type: text/javascript`、体积约 4xx KB（本例 441898 B）；
- bundle 内含 `"/_admin/v1${r}"` 一类模板拼接 + 大量路由常量；
- 同时出现 `cnc_admin_csrf`（双提交 CSRF）与 `sessionStorage`（会话票据不落 Cookie）。

本例提取到的 `/_admin/v1` 路由（换目标时以实际 bundle 为准）：

```
auth/login  auth/logout  auth/me  auth/password
admin-users  admin-sessions  audit  tenants  keys
channels  channel-config  channel-accounts  channel-accounts/refresh
feature-toggles  settings  settings/modules  settings/:module
proxies  proxies/test  ip-blacklist  fingerprints
request-logs  request-logs/summary  usage-records
subscriptions  subscriptions/summary  inbox  mail-inboxes  cdk
webhooks  webhooks/endpoints  webhooks/flush
pix-short-links  pix-short-links/purge  pix-short-links/summary
releases  releases/current  mfa/secrets
debug/token-captures  debug/proxy-test  debug/relay-stats  debug/approve-hit-rate
idempotency  async-finalize  async-finalize/summary
system  health  support  ads  billing
```

其中 `keys` / `mfa/secrets` / `mail-inboxes` / `channel-accounts` / `webhooks` / `debug/token-captures` 直接指向凭据与密钥面，是后续 `/api/admin/**` 鉴权边界测试的高优先级清单。

### 4) 数据层阴性对照（必做，防把蓝图泄露写成后台沦陷）

```bash
for p in health keys auth/me; do
  curl -sS --noproxy '*' -o /dev/null -w "/_admin/v1/$p %{http_code} %{size_download}\n" \
       "http://$T:8788/_admin/v1/$p"
done
```

期望（本例）：

```
/_admin/v1/health  401 154
/_admin/v1/keys    401 154
/_admin/v1/auth/me 401 154
{"ok":false,"reason":"unauthorized","message":"admin session required","meta":{"requestId":"…","instanceId":"…"}}
```

若任一返回 200 业务 JSON，则升级为后台数据访问控制缺陷，**不是本条**。

### 5) 匿名运行态与业务面

```bash
curl -sS --noproxy '*' "http://$T:8788/readyz"
curl -sS --noproxy '*' "http://$T:8788/healthz"
curl -sS --noproxy '*' "http://$T:8788/api/v2/channels"
curl -sS --noproxy '*' "http://$T:8788/api/v1/stats"
curl -sS --noproxy '*' "http://$T:8788/metrics" -o metrics.txt
```

判据：

- `/readyz` → `200 {"ready":true,"db":true,"redis":true,"instanceId":"<product>-1"}`：匿名自曝 DB 与 Redis 在线（不回吐连接串/host/库名）；
- `/healthz` → `200 {"status":"ok","instanceId":"…","uptimeMs":…}`；
- `/api/v2/channels` → `200`，`data[]` 列出全量支付渠道（name + version + featureKey + capabilities，含 paypal/upi/blik/ideal 等）；
- `/api/v1/stats` → `200`，含 `timezone`、`byDay[]`、`byHour[]` 订单统计；
- `/metrics` → `200 text/plain; version=0.0.4`，通常仅 `nodejs_*` / `process_*`，无 route/channel/status 标签。

### 6) 8789 镜像复验

```bash
curl -sS --noproxy '*' "http://$T:8789/api/v2/channels" -o c8789.json
curl -sS --noproxy '*' "http://$T:8788/api/v2/channels" -o c8788.json
md5sum c8788.json c8789.json
```

判据：两端口 JSON body 逐字节相同（仅响应头多 `Server: nginx/1.31.x`）→ 同一后端，8789 只是 nginx 前置的旧静态目录。注意 8789 的 `/_admin/assets/index-<hash>.js` 哈希与 8788 不同，必须分别从各自 `/_admin/` HTML 现取。

## 四、判据清单

1. `:8788` 响应头 `X-Powered-By: Express` 且无 `Server`；`:8789` 有 `Server: nginx/…`，两侧首页 body 字节数一致 → 同后端双入口；
2. `/_admin/` 200 且含 `<title>…运营后台</title>` 与 `_admin/assets/index-<hash>.js` → 后台 SPA 壳匿名可达；
3. 该 bundle 200 / `text/javascript` / 约 4xx KB，grep 出 40+ 条 `/_admin/v1` 路由与 `cnc_admin_csrf` → 管理接口蓝图与授权模型泄露；
4. `/_admin/v1/{health,keys,auth/me}` 全部 401 + `admin session required` → 数据层鉴权正常，只能定 info-expose；
5. `/readyz` 返回 `db=true redis=true` → 依赖存在性泄露（可作数据库权限方向的派发情报，但不等价于数据库可访问）；
6. 8789 与 8788 的 JSON 响应 md5 相同 → 排除「两个不同应用」的误判。

## 五、常见失败原因

- **只打 8789 却抄 8788 的 bundle 哈希**：两端口静态构建不同，必须从各自 `/_admin/` 的 HTML 里现取 `index-<hash>.js`。
- **走 mitm 代理**：响应可能被改写、注入或截断，导致体积/md5 对比失真；统一 `curl --noproxy '*'`。
- **把 401 当失败**：`/_admin/v1/**` 401 是本条成立的必要阴性对照（证明只是蓝图泄露），不是漏洞不存在。
- **把 SPA 壳 200 当成后台可进**：必须继续 grep bundle 里的路由/授权模型，并核对数据层 401；只报「后台页面 200」说服力不足。
- **bundle 压缩/拆分**：路由可能是 `"/_admin/v1${r}"` 模板拼接，直接 grep 完整路径会漏；同时 grep 引号内的路径片段与 `_admin/v1` 前缀。
- **`/_admin/` 404**：目标可能已收口或后台路径不同；先从首页/robots.txt/静态资源引用找真实入口，不要盲目目录爆破。
- **`/metrics` 或 `/readyz` 被关闭**：部分部署会禁用；缺失不影响「bundle 蓝图泄露」这一主判据。
- **`/readyz` 只说明依赖在线**：未回吐连接串/host/库名，不能据此宣称数据库权限或数据可读。

## 六、边界与证伪条件

- 未取得任何后台数据、未调用任何管理写接口、未做口令尝试；全程只读 GET。
- 若 `/_admin/` 或 `/_admin/assets/*.js` 返回 401/404，或 `/_admin/v1/keys` 返回 200 业务 JSON（真的拿到后台数据），或 `/readyz` 不返回 db/redis 状态，则本结论形态不同，需重判。
- 建议后续只围绕 `/api/admin/**` 与 `/_admin/v1/**` 的鉴权实现做定向测试；bundle 里的 `keys`、`mfa/secrets`、`mail-inboxes`、`channel-accounts`、`webhooks`、`debug/token-captures` 为高价值端点。