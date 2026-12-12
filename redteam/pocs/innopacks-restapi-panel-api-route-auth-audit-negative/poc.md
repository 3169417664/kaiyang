# innopacks/restapi /api/panel 全量路由鉴权审计（阴性）：无未授权路由

## 一、结论（负面情报，别再重复挖）

对 `innopacks/restapi v0.0.1(20260609)` 的 `routes/panel-api.php` 做**全量逐条审计** + 实机复核：除 `POST /login`（自助取 admin token）外，文件内列出的**每一条** `/api/panel/*` 路由都嵌套在 `Route::middleware(['auth:sanctum'])` 组内。**未发现任何漏挂鉴权的业务路由。**

插件目录下也不存在第二个 `Routes/panel-api.php` 覆盖加载。**不要在这套面板上再花预算找未授权 API。**

唯一残留面只有两类，均已有独立条目，直接复用即可：

| 残留面 | 位置 | 已有条目 |
|---|---|---|
| 全局异常 message 原样回显（含绝对部署路径） | `api/*` 全局渲染分支 | kb#1207 |
| 60 次/分钟固定窗口限速 + 四态路由测绘 | `/api/panel/login` | kb#1256 |

## 二、审计对象与结构判据

```
routes/panel-api.php
└─ Route::prefix('panel')->middleware(['panel_api'])->group(...)
   ├─ POST /login                                  ← 唯一不在 auth:sanctum 内（登录取 token）
   └─ Route::middleware(['auth:sanctum'])->group(...)
      └─ 其余全部 /api/panel/* 路由
```

- `panel_api` 中间件组 = `EnsureFrontendRequestsAreStateful` + `ThrottleRequests` + `SubstituteBindings` —— **不含任何鉴权**，鉴权完全依赖内层 `auth:sanctum`。所以只审 `panel_api` 会误判为「无鉴权」，必须看内层嵌套。
- `config/sanctum.php`：`'guard' => ['admin']`。
- 登录成功走 `createToken('admin-token')->plainTextToken`，token 属 admin guard。
- 插件源码内 `find . -path '*/Routes/panel-api.php'` 只有一份，无后加载覆盖。

## 三、如何复核（10 分钟）

```bash
# 0) 拿到组件源码（版本以 /api/panel 响应头/正文为准：v0.0.1(20260609)）
# 1) 全量打印路由与中间件嵌套，逐条确认没有游离在 auth:sanctum 之外的路由
grep -nE "Route::|middleware|prefix|group" routes/panel-api.php
# 2) 确认没有第二份路由文件覆盖
find . -path '*/Routes/panel-api.php' -o -path '*/routes/panel-api.php'
# 3) 确认 sanctum guard
grep -n "guard" config/sanctum.php
```

## 四、实机复核（零凭据，作对照基线）

```bash
RES='--resolve robot.hctopup.com:443:188.114.96.3'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# a) 面板 API 根：200 / 47B "This is Panel Restful APIs for v0.0.1(20260609)"
curl -sk $RES -A "$UA" -D - "https://robot.hctopup.com/api/panel"
#    响应头应带 x-ratelimit-limit: 60、x-ratelimit-remaining: 59

# b) 任一业务路由零凭据：422 / 58B {"success":false,"message":"Unauthenticated.","data":null}
curl -sk $RES -A "$UA" "https://robot.hctopup.com/api/panel/dashboard"
```

判据：`422 / 58B / Unauthenticated.` = 鉴权层在位（**这是阳性基线，不是漏洞**）；若某条 `/api/panel/*` 返回业务 JSON 而非 `Unauthenticated.`，才是漏挂，需单独上报。

## 五、全局异常回显（残留面，指向 kb#1207）

框架全局渲染对 `api/*` 分支：

```php
if ($request->is('api/*')) {
    return json_fail($e->getMessage());
}
```

→ 任意未捕获异常的 `message` **原文**返回客户端。当前已知可触发的只有 `GET /api/home`：

```
file_get_contents(/www/wwwroot/robot.hctopup.com/releases/95/innopacks/restapi/src/Repositories/app_home_data.json):
Failed to open stream: No such file or directory
```

即真实 webroot + `releases/N` + 插件内部目录结构（kb#1207 已记录同一字符串）。**这属于 info-leak，不是鉴权绕过**；审计路由时不要把它误记成「未授权业务路由」。

## 六、边界

- 本结论仅覆盖 `innopacks/restapi v0.0.1(20260609)` 的 `panel-api.php`。其它版本、其它插件自带路由、`/panel/*` 网页路由需另行审计。
- 「全部挂 auth:sanctum」不等于「全部安全」：仍需看各 handler 内部是否有对象级归属校验（IDOR）。本条目只否证「路由级漏挂」。
- `ThrottleRequests` 60/min 是唯一的全局保护，不代表账号锁定；见 kb#1256。

## 七、什么时候可以推翻本结论

1. 发现新增版本/插件在 `auth:sanctum` 组外注册了 `/api/panel/*` 路由；
2. 实机探测某条 `/api/panel/*` 零凭据返回业务 JSON（非 `Unauthenticated.` / 非 `route could not be found`）；
3. 中间件组或 `config/sanctum.php` 的 guard 配置被改动。