# CodeIgniter 4 后台控制器漏挂 auth filter + 开发模式回显部署路径

## 漏洞形态
CI4 的鉴权通常写在 `app/Config/Filters.php` 的 `$filters` / 路由组 `['filter' => 'auth']`。当新增控制器的路由组漏写 filter，或控制器直接暴露在 `$routes-&gt;autoRouteImproved` 通配下，就会出现「登录页要鉴权、业务控制器不要鉴权」的错位。

本实例两类证据：
1. **鉴权错位**：`/panel/...` 下的业务控制器匿名可达，返回业务 JSON/HTML（非 302 登录页），而首页/仪表盘仍正常 302 → 证明不是整站鉴权失效，而是逐控制器漏挂。
2. **开发模式未关**：异常页回显绝对路径 `/var/&lt;site&gt;/admin-portal/...`、CI4 版本与堆栈，进一步给出 `app/Controllers/...` 的文件名，用于确证路由归属。

## 前置条件
- 目标为 CodeIgniter 4（指纹：`Set-Cookie: ci_session=...`、`X-Powered-By: PHP/x.y.z`、`/index.php/&lt;controller&gt;` 与 `/&lt;controller&gt;` 双路由、`/index.php/` 可达）。
- 零账号零 Cookie；`curl -sk --noproxy '*'` 直连（平台 mitm 代理会改写响应或注入拦截页 = 假阴性）。

## 一、三步定性
```bash
H='https://&lt;admin-host&gt;'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 0) 正控（必做）：受保护入口应 302 到登录页，证明鉴权层本身在工作
curl -sk --noproxy '*' -A "$UA" -D - -o /dev/null "$H/" | head -6
#   期望 302 + Location: .../login（或 200 登录页）。这是排除「整站裸奔」的关键对照。

# 1) 枚举控制器（来自前端 bundle / robots.txt / 目录名 / 常见命名）
for c in dashboard users orders finance kyc report setting api admin; do
  printf '%-10s ' "$c"
  curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download} %{redirect_url}\n' "$H/$c"
done

# 2) 命中判据：某控制器 200 + 业务内容（JSON 含 data/rows 或 HTML 表格），
#    而正控首页仍 302 → 该控制器漏挂 filter。

# 3) 开发模式：故意触发异常（缺参 / 类型不符），看是否回 CI4 异常页
curl -sk --noproxy '*' -A "$UA" "$H/&lt;controller&gt;/view?id[]=1" | grep -E '/var/|/www/|app/Controllers|SYSTEMPATH|APPPATH'
```

## 二、判据（三件套）
1. 正控入口 302/登录页 ⇒ 鉴权层存在；
2. 目标控制器 200 且返回真实业务数据（不是 SPA 兜底页、不是统一错误页）；
3. 异常页出现绝对路径与 `app/Controllers/&lt;X&gt;.php` ⇒ 确证该路由确实落在应用层，且 Environment=development。

**反向校准**：若所有控制器都 200 且返回同一份 HTML，是 CI4 的 SPA/404 兜底，不是未授权。

## 三、开发模式带来的额外坐标（可迁移到 nday 匹配）
- `/var/&lt;site&gt;/admin-portal/` ⇒ 部署根与项目名（本例项目名 `admin-portal`，与主域业务系统同名，说明是同一 Git 仓库的后台分支）；
- CI4 版本（`SYSTEMPATH` 或异常页头部） ⇒ 对照 CI4 已知 CVE（如 debugbar / session 反序列化）；
- `app/Controllers/...` 文件名 ⇒ 直接给出后台功能清单，可据此猜更多未挂 filter 的路由。

## 四、影响与边界
- **成立**：匿名读取后台业务数据 / 触发后台读接口，具体危害取决于漏挂控制器的方法集（只读 vs 含写方法需逐个验证，不要默认可写）。
- **不成立**：不等于拿到管理员会话或后台 RCE；`/panel` 下写操作必须单独验证，且需要 CSRF token 的接口会被拦（CI4 默认 `csrf` filter 可能仍生效）。
- 与本靶标另一条（CI4 DebugBar 生产误开，见同域 debugbar 条目）同源但不同点：那条是 profile 采集（含 Cookie 明文），本条是路由级缺失鉴权。两者可串联：debugbar 拿会话 → 本条读后台。

## 五、修复
- 在 `Config/Routes.php` 用路由组统一挂 `['filter' => 'auth']`，不要依赖开发者逐控制器添加；
- 打开 `autoRouteImproved` 时必须配全局 `auth` filter 与白名单；
- 生产环境 `CI_ENVIRONMENT = production`，关闭 `display_errors` 与 `$globals['devURL']`。

## 证据锚点
task#239 / finding_id=3302（finding_checks.verdict=verified，findings.status=confirmed）：admin.betterwin.com 后台多个控制器匿名 200 返回业务内容，而首页/仪表盘仍 302 登录页；异常路径回显 `/var/&lt;site&gt;/admin-portal/...` 绝对路径与 CodeIgniter 框架栈，坐实 Environment=development。