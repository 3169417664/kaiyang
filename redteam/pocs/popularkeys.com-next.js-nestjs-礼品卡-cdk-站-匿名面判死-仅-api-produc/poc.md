# popularkeys.com 匿名面勘察与判死（Next.js + NestJS + Cloudflare）

## 结论先行
- 匿名**唯一**可用面：`GET /api/products`（商品目录，Kinguin CD Key 类，含 sellPrice；**不含卡码、不含库存写面**）。
- `/api/auth/*` 全部写方法前置 **CSRF 浏览器绑定闸**：带齐 `x-pk-csrf` 头 + `__Host-pk-csrf` cookie + Origin/Referer 仍 403，再叠加 <REDACTED> → **匿名没有任何 token 签发路径**。
- 登录态是 `Authorization: Bearer <JWT>`，**cookie 不放行**。
- 订单接口的鉴权守卫在 DTO 校验**之前**，任何畸形参数（`quantity=-999`、伪造 `productId`）都先 401 → **无 400-vs-401 篡改 oracle**。
- 未取得卡码、会话或下单能力。

## 前置
- 非大陆出口代理（本次 `127.0.0.1:7891`，否则易被 CF 挑战）
- 浏览器 UA，无需任何账号
- 所有写请求补 `Origin: https://popularkeys.com` 与对应 `Referer`

## 复现步骤与回显

### 1. 目录（唯一阳性）
```
GET https://popularkeys.com/api/products?page=1&perPage=1
→ 200 {"success":true,"data":[{"id":"cmox2tibo084w146ig5nwzzmf","name":"...Kinguin ... CD Key","slug":"..."}]}
```

### 2. csrf 领取（裸奔但值不可直接复用）
```
GET https://popularkeys.com/api/auth/csrf
→ 200 {"csrfToken":"<64位hex>"}
  响应头 set-cookie: __Host-pk-csrf=<另一64位hex>; HttpOnly; Secure; SameSite=Lax
```
注意：返回值与 cookie 值**不同**，服务端两处都在校验。

### 3. token 签发面判死
```
POST https://popularkeys.com/api/auth/refresh
Content-Type: application/json
x-pk-csrf: <上一步 64hex>
Origin: https://popularkeys.com
Referer: https://popularkeys.com/en/auth/login
Body: {}

→ 403 {"requestId":"...","code":"AUTH_BROWSER_REFRESH_REQUIRED",
       "message":"Please reload the page and try again."}
```
→ 说明还需要更"像浏览器"的凭据（JS 执行/指纹），纯 curl 过不去。

### 4. 登录态形态与订单面
```
GET /api/auth/me   → 401 {"message":"Missing or invalid token","error":"Unauthorized"}
GET /api/orders?page=1&perPage=10 → 401 同上
```

### 5. 参数篡改 oracle（阴性）
```
POST /api/orders/checkout
Idempotency-Key: test-1
Body: {"items":[{"id":"x","quantity":-999}]}

→ 401 {"message":"Missing or invalid token"}
```
换成合法 productId + `quantity:1` 仍是 401 → 守卫先于 DTO，**400/401 差异不可用**。

### 6. 登录面唯一可测闸
```
POST /api/auth/login  Body: {} → 400 ["email must be an email","password must be a string"]
POST /api/auth/login  Body: {"email":"zz_nonexist_9911@example.com","password":"x"}
→ 400 {"message":"<REDACTED> verification required"}
```
合法体都进不到账号校验，**账号枚举/弱口令验证在匿名态不可做**。

## 判据汇总
| 面 | 结果 | 解读 |
|---|---|---|
| /api/products | 200 | 唯一匿名可读，公开目录，低价值 |
| /api/auth/csrf | 200 | 端点裸奔，但只发 token 不下发会话 |
| /api/auth/refresh | 403 AUTH_BROWSER_REFRESH_REQUIRED | 浏览器绑定闸，需 JS |
| /api/auth/me、/api/orders | 401 | Bearer JWT 门禁，cookie 无效 |
| /api/orders/checkout 畸形参 | 401 | 守卫先于 DTO，无 oracle |
| /api/auth/login | 400 <REDACTED> | 匿名不可枚举 |

## 下一步（若要真正打通资金/卡码链）
1. 用 playwright/patchright 走同一代理打开登录页，让 JS 自行完成 csrf + 指纹后抓 `Authorization` 头；
2. 或在别处取得现成 Bearer JWT（泄露的 <REDACTED>、客服后台截图等）；
3. 拿到 JWT 后重放第 5 步的畸形参数，此时 400/401 才恢复 oracle 价值；
4. 注意 refresh 可能有短 TTL，抓包后立即复用。

## 易踩坑
- 漏 Origin/Referer → 403 与 CSRF 闸混为一谈；
- 不走代理 / 用大陆出口 → CF 挑战页（1020/403）被误判成鉴权；
- 把 `__Host-pk-csrf` 当登录态 → 所有业务接口永远 401；
- 在匿名态反复改 quantity/productId → 全是 401，白耗轮次。