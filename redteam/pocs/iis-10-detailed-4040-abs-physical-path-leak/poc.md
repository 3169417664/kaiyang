# IIS 10.0 详细错误页（404.0）泄露绝对物理路径

## 前置条件
- 源站为 Microsoft-IIS/10.0 + ASP.NET（响应头 `X-Powered-By: ASP.NET`，页面 meta/头可带 `X-Aspnet-Version: 4.0.30319`）。
- 站点 HTTP 错误页为 IIS **详细错误**（`system.webServer/httpErrors errorMode="Detailed"`，或 detailedLocalOnly 但对远端也生效）。
- 前面通常有反向代理/WAF（本例 openresty + 云 WAF，响应带 `Server: openresty`、`Set-Cookie: acw_tc=...`），且**该 Host 的 WAF 策略放行回源**；同一家族里主站 Host 可能被 WAF 整体拦截，旁路子域 Host 却是通的。
- 无需认证、无需 Cookie、无需登录态。

## 复现

```bash
# 1) 触发：任意不存在的深层路径（推荐 /api/<随机>/Nonexistent）
curl -sk -D - "https://<TARGET_HOST>/api/<RANDOM>/Nonexistent" -o iis404.html

# 2) 阳性对照：同一 Host 根路径应正常 200
curl -sk -D - "https://<TARGET_HOST>/" -o root.html
wc -c iis404.html root.html
```

### 期望回显（实测样本）

```
HTTP/1.1 404 Not Found
Content-Length: 4773
Content-Type: text/html; charset=utf-8
Server: openresty
X-Powered-By: ASP.NET
Set-Cookie: acw_tc=...;path=/;HttpOnly
```

正文关键字段：

- `<title>IIS 10.0 详细错误 - 404.0 - Not Found</title>`
- 物理路径：`e:\wwwroot\<site>\WebRoot\api\<RANDOM>\Nonexistent`
- 错误代码：`0x80070002`（系统找不到指定的文件）
- 登录方法 / 登录用户：**匿名 / 匿名**
- 模块：`IIS Web Core`、`StaticFileModule` 一类
- 请求 URL：完整回显（含用户可控路径段）

对照根路径：`200 OK`、`Content-Length: 14453`、正常业务登录页 —— 证明上面那个 404 页不是 WAF 的统一错误页，而是源站 IIS 生成后原样透出。

## 判据
三条同时成立：
1. 404 + `X-Powered-By: ASP.NET`；
2. 正文含「物理路径」且带**盘符绝对路径**与「0x80070002」；
3. 登录方法/用户为匿名。

再叠加阳性对照（根路径 200），排除 WAF 伪影。

## 失败时的常见原因
- `httpErrors errorMode="Custom"` → 返回自定义 404，不回显路径。
- 前端 SPA / URL Rewrite 把兜底路径 rewrite 成 200（换更深的 `/api/<rand>/Nonexistent` 或带扩展名的静态路径再试）。
- 路径命中已存在目录 → 返回 403.14 / 目录列表，不是 404.0（换随机段）。
- WAF 直接拦截并返回自家错误页 → 对比 body 特征、字节数、是否含 `acw_tc` 之外的统一模板；换同族子域 Host 试。
- 源站根本不是 IIS（nginx/Apache 的 404 不含「详细错误」字样）。
- 先返回 401/403 → 说明授权/请求筛选层在静态文件模块之前就拦了，404.0 不会出现。

## 后续利用价值
- 直接拿到 Web 根绝对路径（盘符 + 站点目录名 + 应用子目录），是后续**备份文件/配置文件穷举**、**路径穿越基准**、**上传落地路径推断**的坐标。
- 与 ASP.NET 500 YSOD 泄露（虚拟路径 ~/...、程序集名、调用栈）互补：一个给物理根，一个给应用结构。
- 本身不含凭据与业务数据，务必按 low 收口，不要拿它当"服务器权限/数据库"证据。
