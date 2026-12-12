# acg-faka 部署登录墙证伪：KB 1872/1873/2608 三条弹药无入口（负结论）

## 前置条件
- 目标：http://204.77.130.34:18080（nginx/1.31.8 + PHP/7.4.33，ThinkPHP 双 404 基线：随机路径 404/5156B「发生错误」页、GET / 200/979B）
- 工具：curl -sk --http1.1 -m 20，出口 socks5 127.0.0.1:7891

## 复现步骤（每步含判据）

### 1. 前端路由层全部强制登录（非 nginx 403 拦截形态）
POST /user/api/index/commodity
Content-Type: application/x-www-form-urlencoded
body: page=1&limit=1
→ 期望/实测：HTTP/1.1 302 Found; Location: /login.html
（同路径 GET 也 302；action 首字母大写 /user/api/index/Commodity 同样 302 —— 说明 1873 的"大小写绕过"形态不适用：本站根本没有 nginx 403 拦截，是应用层登录墙）

### 2. s 编码路由仍走登录墙（1872 绕法证伪）
POST /index.php?s=%2Fuser%2Fapi%2Findex%2Fcommodity
body: page=1&limit=1
→ 期望/实测：302 Found; Location: /index.php/login.html
（路由被内核消化、重定向前缀变成 /index.php/，仍进登录墙，说明 1872 的"nginx 按 URI 拦 POST"前提不存在）

### 3. 2608 验证码端点不存在
GET /user/captcha/image?action=adminLogin
→ 期望/实测：302 Found; Location: /login.html

### 4. 2608 后台 API 登录通道不存在
POST /admin/api/authentication/login
body: username=admin&password=<REDACTED>&captcha=0000（空 body 同测）
→ 期望/实测：404 + 5156B「发生错误」页
POST /api/admin/authentication/login → 404 {"code":404,"msg":"An error occurred"}

### 5. 后台表单轴仍在（唯一活的通道）
POST /admin/index/login
body: username=admin&password=<REDACTED>
→ 200「__token__不能为空」，跳 /admin/index/index —— ThinkPHP 表单 token 校验正常，需先取 token。

## 意外发现：独立 JSON API 层 /api/*
本站存在与 /user/api/* 不同的独立 JSON API 层 /api/*（如 /api/admin/* 返回 {"code":404,"msg":"An error occurred"}），/api/user/login 有 500/参数分叉与注册邮箱域名白名单 —— 后续新维度，值得单独审计。

## 失败时的常见原因
- 看到 302→/login.html 就以为能照 1872/1873 绕：本站拦截发生在应用层（框架 auth 中间件），不是 nginx；绕 nginx 无意义。
- /admin/api/* 404 是 5156B「发生错误」页（应用 404），与 /api/* 404 的 JSON 错误不同，两个是不同栈。
- 走系统代理未指定 socks5 出口会导致全阴性假结论。