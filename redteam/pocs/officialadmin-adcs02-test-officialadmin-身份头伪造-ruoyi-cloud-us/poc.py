## 复现（判据矩阵）
1) 登录取 token（生产）：
POST https://officialadmin.adcs02.top/api/admin-api/auth/v1/user/login
{"loginEmail":"daliang@devadcs01.top","password":"Test123456","recaptchaToken":"123456"} → code:0, data.userId=2110179449814290432, token(287B HS512)

2) 基线：GET /api/admin-api/system/config/getConfigByKey?configKey=sys.index.skinName
  - header token=<jwt> → 200 46B {"code":1004,"msg":"没有权限"}
  - 无 token → 200 39B {"code":10,"msg":"login.token.invalid"}
GET /api/admin-api/system/user/getUserDetail
  - header token=<jwt> → 200 217B data.userId=2110179449814290432（本人）
  - 无 token → code:10

3) 头矩阵（值取他人 userId 2110179440326774784 / user_key 32hex / username）：
X-User-Id, X-UserId, X-User-Name, X-Username, X-User-Key, user_id, user_key, userName,
X-Gateway-User-Id, X-Inner-Auth: inner, X-Inner-Token, from-source: inner
  → 带 token 全部 217B code:0 且 userId 不翻转；去 token 全部 39B code:10
  → config 叠加 from-source+user_id / username:1 全部 46B code:1004，与随机值阴性对照逐字节同态

4) test-officialadmin.devadcs01.top 同四态/同头复验，全部同态。

## 结论
ad-bff 网关在转发前覆盖客户端传入的 RuoYi-Cloud HeaderFilter 头，下游只认 token 派生的 SecurityContext，身份头伪造不可行；system:config（1004）不能经此绕过。未覆盖面：内网直连 ad-system-server 92xx 端口（HeaderFilter 侧）；源站 18.138.108.53 仅 80/443 对外。

## 附带
GET /api/admin-api/auth/sso/metrics 匿名 200（237B）：successValidations=14, failedValidations=286, rateLimitTriggers=227, totalValidations=300；生产与测试两域返回字节相同（共享 ad-auth 后端/计数）。GET /api/admin-api/auth/sso/validate 匿名 → code:7001 系统繁忙。