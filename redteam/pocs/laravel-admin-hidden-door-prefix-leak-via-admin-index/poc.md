# Laravel 后台「隐藏登录门」被 /admin/index 未认证回显泄露

## 适用/前置
- 自研 Laravel 后台管理控制中心，管理员为防扫描采用「随机化 door 前缀」隐藏登录门（真实登录页形如 `/admin/door-<随机串>/login`），而 `/admin`、`/admin/login`、`/login`、`/manage`、`/backend`、`/system` 等常规路由刻意返 404。
- 无需任何凭据（匿名，无 Cookie / 无 Authorization）。
- 目标可直连（CF 后亦可，用浏览器 UA + `--noproxy '*'` 避免 fake-ip 劫持）；后台独立域名常先由前台 `/api/system/configs?group=system` 的 `site_domain` 获得。

## 判据（请求与回显）
1) 匿名探测受保护后台控制器的「壳」路由（任一即可能命中）：
 ```
 GET /admin/index HTTP/1.1
 Host: <后台域名>
 User-Agent: Mozilla/5.0
 （不使用 Cookie / Authorization）
 ```
 期望：未登录应 302 跳登录页或直接 401；若返回 **200** 且响应体出现 JS 重定向并明文带内部登录路径，即命中。实测回显：
 ```html
 <script>target186.example.com.alert("登录超时，请重新登录");
 target186.example.com.location.href="https://target183.example.com/admin/door-9f3k2p7xq8/login";</script>
 ```
 其中 `door-9f3k2p7xq8` 即隐藏登录门前缀（每站随机）。

2) 验证泄露路径即真实登录页：
 ```
 GET /admin/door-<随机串>/login HTTP/1.1
 Host: <后台域名>
 ```
 期望：200 返回后台登录表单（`<meta name="csrf-token">` 等 Laravel 特征）。

3) 负控（确认常规路由确被隐藏，避免误判）：
 ```
 对 /admin /admin/login /login /manage /backend /system 逐个 GET → 期望均 404
 ```
 这些仍 404 而 /admin/index 回显 door 前缀，才说明「隐藏登录门防护失效」成立。

## 成立标准
- 匿名 GET 受保护控制器路径返回 200 且响应体明文含 `/admin/door-<随机>/login`（或同类真实登录路径）→ 隐藏登录门暴露，成立。
- 该路径 GET 返回登录表单 → 可直接转入后台弱凭据验证 / 登录限速探测 / 2FA 强度验证。

## 常见失败原因
- 403 / Cloudflare 挑战：补桌面 UA、`Accept: application/json`、Referer。
- 返回 SPA 外壳 HTML：被 fake-ip 劫持，改 `--noproxy '*'` 或 `--resolve` 钉真实 IP。
- /admin/index 直接 302/401：该站未泄漏（部分版本正确重定向）——换其它控制器名（如 /admin/home、/admin/main、/admin/dashboard）再试。
- 拿到 door 路径但登录页也 404：前缀可能过期（每次会话重新随机），需在同一会话时效内立即使用。

## 后续利用路线
- 用泄露的真实登录门做后台弱凭据验证（管理端常见 admin/品牌词+888 等），注意登录限速（部分按 X-Forwarded-For 计键可伪造 XFF 绕过）。
- 结合同接口/配置泄露的 2FA 开关判断是否强制二次验证，决定直接口令爆破或走 2FA 绕过/会话固定。
- 站群场景：door 前缀每站独立，但控制器壳路径（/admin/index）常为同一套代码，可对同栈克隆站批量同法取门。
