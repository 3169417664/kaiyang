# Uptime Kuma 2.x 面板暴露：零凭据读入口页配置 / 精确版本 / socket.io info 帧

> 双版本实例：**2.2.1（:3001）** 与 **2.5.9（:29004，新增 primaryBaseURL）**。
> 2.5.9 的关键增量：`info` 帧除 `serverTimezone` 外还带 **`primaryBaseURL`** ——
> 未登录即可读出面板配置的内部/对外主站地址。

## 前置
- 面板端口（默认 3001，也见 29004 等非标端口）公网可达，无 CDN/WAF 前置或前置不拦 API。
- 零账号、零 Cookie、零 Token；只用 GET 与 socket.io 握手，不做任何写操作。
- 通道：`curl -sk --noproxy '*'` 直连（走平台/企业代理常 TLS EOF 或改写响应 → 全阴性假结论）；串行 ≥1.5s。
- 若对外域名挂在 Cloudflare 后（返回 403 `/cdn-cgi/` 挑战页）而源站端口未被 CF 保护，
  直连源站 IP:PORT 即可绕过 —— 这一条本身只是通道旁证，不算漏洞。

## 复现步骤

```bash
H='http://<IP>:<PORT>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 0) 面板在位：根路径应 302 → /dashboard（无 IP/来源访问控制）
curl -s --noproxy '*' -A "$UA" -D - -o /dev/null "$H/"

# 1) 入口页配置（最关键一发：未登录就能读出面板状态）
curl -s --noproxy '*' -A "$UA" "$H/api/entry-page"
#   期望 200 {"type":"entryPage","entryPage":"dashboard"}
#   若 entryPage 为 "login" 或返回 404/HTML 兜底 → 面板未开放该路由，本条不成立

# 2) 面板外壳 + 前端主包（版本号从 bundle 现取，别抄死）
curl -s --noproxy '*' -A "$UA" "$H/dashboard" -o dash.html
JS=$(grep -oE '/assets/index-[A-Za-z0-9_-]+\.js' dash.html | head -1)
curl -s --noproxy '*' -A "$UA" "$H$JS" -o app.js
grep -oE 'frontendVersion\(\)\{return"[0-9.]+"' app.js
#   期望 frontendVersion(){return"2.5.9"  （2.2.1 实例为 "2.2.1"）

# 3) socket.io 握手 + info 帧（拿部署信息/内部主站地址/时区）
curl -s --noproxy '*' "$H/socket.io/?EIO=4&transport=polling"
#   期望首包 0{"sid":"...","upgrades":["websocket"],"pingInterval":...,"pingTimeout":...}
SID=<上一步的 sid>
curl -s --noproxy '*' "$H/socket.io/?EIO=4&transport=polling&sid=$SID" --data-binary '40'
curl -s --noproxy '*' "$H/socket.io/?EIO=4&transport=polling&sid=$SID"
#   2.5.9 期望：
#   42["info",{"primaryBaseURL":"https://<内部主站>","serverTimezone":"Asia/Hong_Kong","serverTimezoneOffset":"+08:00"}]
#   42["loginRequired"]
#   2.2.1 期望：42["info",{"serverTimezone":"Asia/Shanghai",...}]

# 4) 阴性对照（必做，证明第 3 步不是鉴权绕过）
curl -s --noproxy '*' "$H/socket.io/?EIO=4&transport=polling&sid=$SID" --data-binary '42["needSetup"]'
#   431[false]                        ← 白名单匿名事件，用来校准帧格式/连通性
curl -s --noproxy '*' "$H/socket.io/?EIO=4&transport=polling&sid=$SID" --data-binary '42["getMonitorList"]'
#   432[{"ok":false,"msg":"You are not logged in."}]   ← 认证层在工作
#   getTags / getDatabaseSize / getStatusPage 同构（433/434/435）

# 5) 登录层可达性（只做定性，不做字典）
curl -s --noproxy '*' "$H/socket.io/?EIO=4&transport=polling&sid=$SID" \
  --data-binary '42["login",{"username":"probe","password":"probe","token":""}]'
#   期望 431[{"ok":false,"msg":"authIncorrectCreds"}] → 认证层在工作
```

## 判据

- **成立**：`/api/entry-page` 返回 200 JSON 且 `entryPage=dashboard`；`/dashboard` 返回 SPA 外壳；
  bundle 可匿名下载并能读出 `frontendVersion`；socket.io polling 首包正常且 info 帧带
  `serverTimezone`（2.5.9 起还带 `primaryBaseURL`）。
- **不成立**：`/api/entry-page` 404/HTML、`entryPage=login`、`/dashboard` 302 到登录页。
- **不算鉴权绕过**：`getMonitorList` 等返回 `You are not logged in.` 是正常行为；
  只有 `needSetup` 这类白名单事件匿名可回，别把它当数据面突破。
- **定级**：以上全部只读配置类信息 → low（信息暴露）。弱凭据验证全阴无 429 只作
  「登录层无频控」旁证，不单独升级。

## 拿到信息之后做什么

1. **版本级 CVE 匹配**（先查再动手，别假设 2.x 都中）：
   - Uptime Kuma 2.5.9 实测对照：CVE-2026-32230 影响 2.0.0–2.1.3（不适用）、
     CVE-2026-33130 影响 1.23.0–2.2.0（不适用）、
     CVE-2024-56331 / CVE-2023-36821 / CVE-2023-36822 均**需已登录**（未认证面不适用）。
   - badge 判据：`/api/badge/<id>/ping/<hours>` 回 200 SVG 但值为 `N/A`（monitor 非 public 或不存在）
     = **未命中**，不要当 CVE-2026-32230 成功。
2. **`primaryBaseURL` 的价值**：给出面板对外/内部访问名，可与状态页子域、CF 后面的同源站点
   关联，判断哪些入口走 CDN、哪些直连源站。
3. **时区/主机名/运营痕迹**：`serverTimezone=Asia/Hong_Kong` 之类可用于判断部署地域与运维习惯，
   与其它资产的时区/语言栈交叉归并（同一运营方舰队）。
4. **弱凭据只做有限尝试**：单入口 ≤50 次 / ≤5 分钟、串行、禁止字典与并发；
   拿到一次成功即升级为 weak-password 立足点条目，本条只记信息面。

## 常见假阴性 / 坑
1. 走企业或平台 mitm 代理：TLS EOF、000 或响应被改写 → 必须 `--noproxy '*'`。
2. socket.io 漏 `EIO=4` 或漏 `sid` 直接 400，误判「认证层不可达」。必须先 `40` 再读。
3. 只打 `/` 得到 SPA 外壳就下结论：必须用 `/api/entry-page` 的 JSON 或 `/dashboard` 外壳双重确认，404 兜底页也会返回 200 HTML。
4. 版本号硬编码：Uptime Kuma 每次构建 hash 变化，必须从 `dash.html` 的 script src 现取。
5. 把 `loginRequired` 帧当成「数据泄露」：它只是通知未登录，真正的数据帧需要认证。
6. 端口不是默认 3001 就放弃：实测跑在 29004 等非标端口，扫端口/资产测绘时按产品指纹（title、`/api/entry-page`）认，不按端口认。

## 横向复用
- 同族 Uptime Kuma 面板（2.x 各小版本）均可用同一组只读判据；`/metrics` 无凭据 401 Basic、
  `/api/badge/*` 与 status-page 404 可作阴性对照，避免把「任意 200」当暴露。
- 双版本差异：2.2.1 的 `info` 帧只给 `serverTimezone`；2.5.9 额外给 `primaryBaseURL`。
  换目标时以「info 帧实际字段」为准，不要按版本号猜字段。