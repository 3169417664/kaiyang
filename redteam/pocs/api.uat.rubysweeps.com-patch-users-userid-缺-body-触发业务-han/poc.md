# api.uat.rubysweeps.com — 认证后业务 handler 未捕获异常回显堆栈

## 结论
UAT 后台 API 的全局错误处理器在业务 handler 抛未捕获异常时返回 **HTTP 500 + 完整 Node 堆栈**（Express 默认/development 风格）。认证用户向 `PATCH /users/{userId}` 发送**无 body**（或 `Content-Type: text/plain`）请求即稳定触发，泄露：

- 部署根 `/usr/app`、单文件 bundle 路径与行号：`/usr/app/server.js:75626:29`
- Express5 + `router` 中间件调用链：`node_modules/router/lib/layer.js:152:17`、`route.js:157:13`
- 业务路由注册位置：`/usr/app/server.js:74148:11`

与既有 finding（`/sumsub/webhook` 解析层堆栈、未认证）同源，但本条是**业务 handler 级**、需要有效 Firebase 身份；未泄露 env/secret。

## 前置条件
1. 一个 UAT 自建 Firebase 账号（项目 `rubysweepsmvp-uat`）及其 refreshToken。
   - 首次造号可能需过 App Check；实测 **App Check 未覆盖 `securetoken` 刷新端点**，可用历史 refreshToken 免打码续签 idToken。
2. 请求头：`Authorization: Bearer <idToken>`、`X-User-ID: <uid>`、`Origin: https://dashboard.uat.rubysweeps.com`。
3. 目标可达（UAT 与生产是不同域名/后端，生产同类错误仅返回 21B 纯文本）。

## 复现步骤

### 1) securetoken 刷新拿 idToken（未触发 App Check）
```
POST https://securetoken.googleapis.com/v1/token?key=<UAT_WEB_APIKEY>
Content-Type: application/x-www-form-urlencoded

grant_type=refresh_token&refresh_token=<UAT_REFRESH_TOKEN>
```
期望：`200 {"id_token":"eyJhbGciOiJSUzI1NiIs…","user_id":"<uid>","expires_in":"3600"}`

### 2) 缺 body 触发业务 handler 异常（主判据）
```
PATCH https://api.uat.rubysweeps.com/users/<uid>
Authorization: Bearer <idToken>
X-User-ID: <uid>
Origin: https://dashboard.uat.rubysweeps.com
（无 body、无 Content-Type）
```
期望：`500`、约 386 字节：
```
TypeError: Cannot set properties of undefined (setting 'userId')
    at UserRoutes.routes.handler (/usr/app/server.js:75626:29)
    at Layer.handleRequest (/usr/app/node_modules/router/lib/layer.js:152:17)
    at next (/usr/app/node_modules/router/lib/route.js:157:13)
    at /usr/app/server.js:74148:11
```

### 3) 正常请求对照（排除鉴权/路由因素）
```
PATCH https://api.uat.rubysweeps.com/users/<uid>
Content-Type: application/json

{"nickname":"x"}
```
期望：`200 {"userId":"<uid>","nickname":"x",…}`

## 判据
- HTTP 500 + 正文含 `at <Class>.<method> (/usr/app/server.js:<行>:<列>)` → 成立。
- 同一路由正常 body 返回 200 → 证明 500 是缺 body 导致的类型错误，可稳定复现。
- 生产同接口返回 21B `Internal Server Error` → 仅 UAT 开放堆栈，不要误判为通用缺陷。

## 同类可扩展触发点（同后端、未逐一验证）
- `POST /user/hubspot/authenticate` → 500 AxiosError 404 栈（说明错误处理器对第三方调用异常同样原文回显）。
- 任何接受可选 body 的 handler，发空 body / 错 Content-Type 都可能走到同一条错误处理器。

## 影响与边界
- 泄露：部署绝对路径、单文件 bundle 行号、Express/router 版本与中间件顺序、业务路由注册位置。
- 未泄露：env、密钥、源码内容、SQL。
- 用途：为后续路径/结构推测、依赖版本定位与漏洞面收敛提供依据；单独不足以直接提权。
- 参考价值：**仅 UAT 暴露**；生产已回收错误详情，属于典型的「非生产环境比生产更危险」问题。

## 复现来源
2026-11-10 ~21:30-22:00 CST，ARTEX macOS 本机 python3 requests 经平台 MITM 代理对 `api.uat.rubysweeps.com` 实测；原始回显落盘于任务工作目录 `data/tasks/36/i21686/{mint_refresh.py,probe_nobody.json,probe_handler.json}`。凭证（refreshToken/idToken）已脱敏。
