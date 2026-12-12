# Strapi 5 /cms-api 改密后旧 JWT 仍有效（无可吊销机制）

## 前置
- 目标 Strapi 5 users-permissions 经反代暴露在 `/cms-api` 前缀（`/cms-api/auth/*`、`/cms-api/users/me`）。
- 自建账号即可：`POST /cms-api/auth/local/register` 匿名注册常返回 confirmed JWT（本目标开放）。
- 持有该账号改密前签发的旧 JWT。
- 建议直连源站（`--resolve` + Host）以避开边缘干扰；本机有代理时 `--noproxy '*'`。

## 1) 旧 JWT 基线
```http
GET /cms-api/users/me HTTP/1.1
Host: webapi.fameex.com
Authorization: Bearer <OLD_JWT>
```
→ `200 {"id":<uid>,...}`

## 2) 用旧 JWT 改密
```http
POST /cms-api/auth/change-password HTTP/1.1
Host: webapi.fameex.com
Content-Type: application/json
Authorization: Bearer <OLD_JWT>

{"currentPassword":"Xx123456789!","password":"NewPass!2761x","passwordConfirmation":"NewPass!2761x"}
```
→ `200 {"jwt":"eyJ...","user":{"id":<uid>,"updatedAt":"..."}}`

## 3) 核心判据：旧 JWT 是否仍有效
```http
GET /cms-api/users/me HTTP/1.1
Authorization: Bearer <OLD_JWT>
```
→ 仍 `200 {"id":<uid>,...}` = **旧会话未吊销**。

## 4) 排除"改密未生效"的误读（必做）
```http
POST /cms-api/auth/local
{"identifier":"<email>","password":"Xx123456789!"}
```
→ `400 {"error":{"message":"Invalid identifier or password"}}`（旧口令失效）
新口令登录 → `200`。两条同时成立才说明是"token 不吊销"而不是"改密失败"。

## 5) 登出/吊销面
```http
POST /cms-api/auth/logout
Authorization: Bearer <NEW_JWT>
Content-Type: application/json

{}
```
→ `403 {"error":{"status":403,"name":"ForbiddenError"}}`
- 无 token 同样 403；`GET /cms-api/auth/logout` → 404。
- 对照：`POST /cms-api/auth/zzzrandom2761` → 405，说明 logout 路由存在但恒 403、不执行吊销。
- 回放 OLD JWT → 仍 200，确认没有任何主动作废手段。
- `?deviceId=dev-xyz` / `X-Device-Id` 头也不影响旧 token。

## JWT 结构
```
header  {"alg":"HS256","typ":"JWT"}
payload {"id":<uid>,"iat":1794969019,"exp":1797561019}   // exp-iat=2592000s = 30 天
```
无 `jti` / `version` / `kid`：服务端只验签名与 exp，改密不改变任何 token 绑定因子。

## 判据汇总
| 观察 | 结论 |
|---|---|
| 改密后旧 JWT 仍 200 | 不吊销 |
| 改密后旧 JWT 401/403 | 已吊销，本条不成立 |
| logout 可调用且使旧 JWT 失效 | 有吊销手段，本条不成立 |
| logout 恒 403/404 | 无主动注销 |

## 常见失败原因
1. 只测"改密返回 200"就下结论 —— 必须回打旧 JWT。
2. 没测旧口令是否 400 —— 可能是改密本身失败。
3. 不同 Strapi 5 实例装配不同：有的加了 jti/版本表，需按三步重新判型。
4. 改密后 `users/me` 返回 401 也可能是新 JWT 覆盖了 Cookie 端，注意全程只用 Authorization 头、不用 Cookie。

## 影响
一旦 JWT 泄露（日志/前端存储/第三方），受害者在最长 30 天内无法通过改密或登出使其失效；只能等服务端侧手工封禁或 exp 到期。危害 medium。