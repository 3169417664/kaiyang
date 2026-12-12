# HC Robot 后台 匿名双接口信息泄露（部署绝对路径 + 管理员邮箱）

## 摘要

`robot.<主域>`（HC Robot 机器人管理后台，`innopacks/restapi` 体系，PHP）存在两个无需任何凭据的 JSON 接口：

| 接口 | 泄露内容 | 响应码 |
|---|---|---|
| `GET /api/home` | `file_get_contents()` 未捕获异常，逐字回显真实 webroot、`releases/<N>` 发布编号、插件内部源码路径 | 200 |
| `GET /api/settings` | 站点配置全文，其中 `icp_number` 字段被误填为管理员邮箱 | 200 |

对照组 `GET /api/panel/dashboard` 返回 `Unauthenticated.`，说明面板鉴权本身正常，上述两处是独立的匿名接口而非鉴权失效。

## 前置条件

- 目标后台子域公网可达，本例 Cloudflare 前置，HTTPS 443。
- 零 Cookie、零 Token、零账号。
- 桌面浏览器 UA 即可；无需 Referer / Origin。
- 若从受限网络访问，注意 TLS 层是否被中间设备切断（先 `--noproxy '*'` 做一次对照）。

## 复现步骤

### 0) 基线锚点：确认鉴权层正常（排除整站鉴权失效的误判）

```http
GET /api/panel/dashboard HTTP/1.1
Host: robot.<主域>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Accept: application/json
```

```http
HTTP/2 200
content-type: application/json

{"success":false,"message":"Unauthenticated.","data":null}
```

### 1) 绝对部署路径泄露（主证据）

```http
GET /api/home HTTP/1.1
Host: robot.<主域>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Accept: */*
```

```http
HTTP/2 200
content-type: application/json

{"success":false,"message":"file_get_contents(\/www\/wwwroot\/robot.hctopup.com\/releases\/95\/innopacks\/restapi\/src\/Repositories\/app_home_data.json): Failed to open stream: No such file or directory","data":null}
```

逐字解析可得到：

- 真实文档根：`/www/wwwroot/robot.hctopup.com`（宝塔面板默认站点目录布局）
- 发布编号：`releases/95`（说明采用 `releases/<N>` + 软链的发布目录规范，可推 `releases/94 …` 历史目录）
- 应用与插件结构：`innopacks/restapi/src/Repositories/app_home_data.json`
- 触发条件：`app_home_data.json` 缺失，读取失败未被捕获，异常消息直接序列化进 JSON 响应体（`success:false` 但 HTTP 状态仍是 200）

### 2) 配置面泄露：`icp_number` 误填管理员邮箱

```http
GET /api/settings HTTP/1.1
Host: robot.<主域>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Accept: */*
```

```http
HTTP/2 200
content-type: application/json

{"success":true,"message":"加载成功","data":{"meta_title":"HC Robot","theme":"default","icp_number":"card_admin@qq.com","panel_logo":"static/media/hc-robot-horizontal-transparent.png","locales":[{"name":"简体中文","code":"zh-cn"}]}}
```

`icp_number` 语义应为 ICP 备案号，实际填的是管理员联系邮箱（`card_admin@…`），属于运维配置错误导致的身份标识暴露；同响应另有面板 Logo 路径、当前主题与语言列表，可用于同族站点指纹关联。

## 判据

三条同时成立即认定：

1. `GET /api/home` → HTTP 200，且 `message` 中出现 `file_get_contents(` 与以 `/` 开头的绝对路径；
2. 该路径包含 `/www/wwwroot/<站点目录>/releases/<数字>/`，能确定 webroot 与发布编号；
3. `GET /api/settings` → HTTP 200，`data.icp_number` 的值形如邮箱（含 `@` 与域名），而非纯数字备案号。

辅助判据：`/api/panel/dashboard` 回 `Unauthenticated.`，证明泄露来自独立匿名接口，而非后台鉴权整体失效。

## 失败 / 误判的常见原因

- **未做负控**：SPA 静态兜底会让任意 `/api/*` 回 HTML 或空 JSON，没有 `Unauthenticated.` 锚点容易把兜底页当泄露。
- **走了本地代理**：代理改写 body 或 TLS 被切断时会得到假阴性/假阳性，换环境先 `--noproxy '*'` 对照。
- **`/api/home` 返回正常首页数据**：说明该版本 `app_home_data.json` 存在，异常分支不复现 —— 是数据文件补上了，不是接口修了。
- **`icp_number` 是真实备案号**：只算站点配置公开（context），不构成本条的管理员邮箱泄露。
- **CDN 缓存**：加时间戳或 `Cache-Control: no-cache` 复测，避免读到旧响应。

## 影响与边界

- 泄露物为「部署结构 + 管理员身份标识」，**不含任何口令、Token 或会话**，本身不产生账号权限；
- 直接用途：同族站点关联（同一 `releases/<N>` + `innopacks/restapi` 结构可跨站指纹）、历史发布目录猜测、管理员账号枚举与口令喷洒的目标化输入；
- 未做（勿当作已验证）：未访问 `releases/94` 等历史目录，未尝试任何口令复用，未据邮箱做账号枚举。

## 时间线与证据

- 2026-11-10 06:47–06:59 UTC，Linux 执行机，`curl` / `python3` 经出口代理 `http://127.0.0.1:17890` 实测；
- 响应逐字落盘：`i57133/b_home`、`i57133/b_set`、`i57133/panel_login.html`；
- 关联 finding_id=1295，verdict=verified，status=confirmed。