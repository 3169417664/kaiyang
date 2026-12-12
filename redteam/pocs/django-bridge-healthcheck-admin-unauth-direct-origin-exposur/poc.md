# Django 内部桥接服务未过 CDN 直连暴露（admin 登录页 + django-health-check 内部状态）

## 适用面 / 背景

- 常见架构：主站前台走 Cloudflare，但**内部聊天桥接 / bot bridge / 内部运营面板**部署在独立 VPS 或独立 /29 段，非 80/443 端口直接绑公网 IP，既无 WAF 也无 IP 白名单。
- 识别线索：≥3 级子域（`bridge.` / `bot.` / `chat.` / `internal.` / `ops.`）解析到非 Cloudflare IP；FOFA/证书标题里同时出现品牌名与内部项目名（如 "X Dashboard"）；同 /29 邻居也带同品牌标题 → 属目标自有基础设施，不是共享托管。
- 技术栈特征：Django 默认 admin + `django-health-check` 插件（默认挂 `/health/`，也常见 `/healthcheck/`、`/healthz/`）。

## 前置条件

- 目标 IP 与端口公网可达；**无需任何凭据**。
- 本机若有系统级 HTTP 代理，必须 `--noproxy '*'` 直连，否则代理 502/超时会污染结论。
- 直连 IP 时要么带正确子域 Host，要么接受 Django 的 400 DisallowedHost（见步骤 3 的判据用法）。

## 步骤

### 0. 资产定位与"绕过 CDN"确认

```bash
dig +short A bridge.<brand>.pro
# 判据：返回的不是 Cloudflare 段（104.x / 172.6x / 188.114.x 等）
```

```bash
# 对照：若走 CF，响应头会出现 server: cloudflare 与 cf-ray
curl -s -I --noproxy '*' http://<IP>:8002/admin/ | grep -iE '^(server|cf-ray)'
# 本例：无任何 CF 头 ⇒ 直连源站
```

### 1. Django admin 存在且无前置鉴权

```bash
curl -s -i --noproxy '*' http://<HOST>:8002/admin/
```

```
HTTP/1.1 302 Found
Location: /admin/login/?next=/admin/
```

```bash
curl -s -i --noproxy '*' -L http://<HOST>:8002/admin/login/?next=/admin/
```

```
HTTP/1.1 200 OK
Content-Type: text/html; charset=utf-8
...<form ...><input type="hidden" name="csrfmiddlewaretoken" value="...">...
```

判据：`302 → /admin/login/` 且跟随得到 200 的 Django admin 登录表单 = 标准 Django 认证入口对外可达。
这是**真实 Django auth**（不是自研登录页），可作低频定向口令尝试入口；但无授权情形下不要广撒字典，且 Django admin 默认无失败锁定、仅有 nginx/应用层限速。

### 2. django-health-check 泄露内部组件与连通性（主判据）

```bash
curl -s -i --noproxy '*' http://<HOST>:8002/health/
```

```
HTTP/1.1 500 Internal Server Error
Content-Length: 6678
... 🔥 System status 🔥
Service                                    Status          Timing
Database(alias='default')                  OK              0.021 s
Cache(alias='default')                     OK              0.026 s
Ping(app=<Celery bridge at 0x...>)         OK              1.018 s
RedisCheck()                               OK              0.008 s
PlatformConnectionCheck(platform='telegram')   OK
PlatformConnectionCheck(platform='slack')      Unavailable: No active slack bot configured
PlatformConnectionCheck(platform='mattermost') OK
Generated at ... with Django Health Check
```

**关键：`/health/` 常以 500 返回健康检查正文**（依赖里存在 critical 检查失败，或配置了非 200 返回）。不要按状态码判"不存在"，必须读 body。

本页泄露的信息价值：

- Database / Cache / Redis 全部 `OK` → 该进程**持有可用的连接串**，是完整业务进程而非空壳；
- `Ping(app=<Celery bridge ...>)` → Celery app 名称暴露服务角色（异步任务/消息桥接），可据此推断队列与 worker 拓扑；
- `PlatformConnectionCheck(platform=...)` 逐项列出 Telegram / Slack / Mattermost bot 的启用状态 → 可推断其 bot token 归属、运营通知链路，以及可能存在的 bot 管理命令面；
- 毫秒级 Timing → 可对内网 RTT/依赖拓扑做粗推断。

### 3. 同机 443 的旁证（ALLOWED_HOSTS 边界）

```bash
curl -s -I --noproxy '*' https://<IP>/ -H 'Host: <主站域名>'
# 期望：Django 400 DisallowedHost（HTML 里含 "Invalid HTTP_HOST header"）
```

说明 `ALLOWED_HOSTS` 未放通主站域名 → 该服务本意只服务自己的子域，主站流量不会打到这里。
换正确 Host 复测：

```bash
curl -sk --noproxy '*' https://<IP>/health/ -H 'Host: bridge.<brand>.pro'
```

同机 443 通常由 nginx 反代到同一 Django（本例 `server: nginx/1.24.0 (Ubuntu)`）。

## 失败时的常见原因

| 现象 | 原因 / 对策 |
|---|---|
| 连接超时 / refused | 8002 只对内网开放，或已被下线 |
| `/health/` 404 | 插件未装或前缀不同：试 `/healthcheck/`、`/healthz/`、`/status/`、`/health/live/` |
| `/admin/` 403 | nginx `allow/deny`、CF Access、或应用层中间件拦截 |
| 响应头有 `cf-ray` / `server: cloudflare` | 打到的是 CF 边缘而非源站；需先做真实 IP 定位（证书 SAN、FOFA、历史 DNS、同 /29 邻居） |
| Django 400 `Invalid HTTP_HOST` | 直连 IP 未带正确 Host；改用 `Host: <该子域>` 或 `curl --resolve` |
| `/health/` 200 但正文只有 "OK" | 是自研探针，不是 django-health-check；无信息价值 |

## 后续推进顺序

1. 用 `/health/` 的 Celery app 名 + 平台连接状态确认这是**聊天桥接服务**，下一步找 bot 命令面（Bridge 类项目常见 `/start`、审核、查询命令），而不是把它当普通 Web 后台硬打。
2. `/admin/login/` 做低频、账号已知的定向尝试（账号可从站内 HTMX 局部接口、邮箱格式、公开主页泄露处收集）；记录是否有限速。
3. 若进入 Django admin：先看 app 列表与 model 清单，再与 `/health/` 的 Database alias 对照，判断是否与 casino 主站共用同一库；**不要默认共用**。共用才谈玩家/订单/资金的横向读取。
4. 同 /29 邻居主机逐台用标题/证书/`/health/` 指纹确认归属，找同类 Django 服务（往往同一套部署模板）。

## 限制 / 未完成项

- 本条实测只到"未授权可读"：admin **口令未突破**，弱口令喷洒脚本已发起但因预算耗尽未取回结果，不计入结论。
- `/health/` 中的 Database/Cache/Redis 连通性是该进程视角，不等于从外部可直接连这些服务；不要据此直接判"Redis 未授权"。
