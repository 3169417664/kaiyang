# Sub2API fork 0.2.20-hema.1 balance 写入面 mass-assignment 阴性收口

## 前置条件
- 目标为 Sub2API fork（gin 后端 + Cloudflare 前置）
- 注册无限速、无验证码、无邮箱验证，可随时新建测试账号
- 一个可解析目标 API 的 HTTP 客户端（建议绕过本机系统代理直连）

## 复现步骤（三步，约 3 分钟）

### 1) register 通道 mass-assignment 测试
```
POST /api/v1/auth/register
Content-Type: application/json

{"email":"<测试邮箱>","password":"<密码>","group_id":1,"balance":999999,"frozen_balance":0,"group":"default","role":"admin","inviter_id":1,"total_recharged":999999}
```
判据：200 注册成功后，GET /api/v1/auth/me 回显 role=user、balance=0、frozen_balance=0、total_recharged=0、allowed_groups=null → 特权字段全被服务端剥离（register 结构体无任何特权字段透传）。

### 2) PUT /user 通道 mass-assignment 测试（Bearer JWT）
```
PUT /api/v1/user
Authorization: Bearer <JWT>
Content-Type: application/json

{"username":"<新用户名>","balance":999999,"frozen_balance":999999,"role":"admin","group_id":1,"total_recharged":999999,"rpm_limit":999,"concurrency":999}
```
判据：200 仅 username 生效，balance=0 / concurrency=10 / rpm_limit=0 全部忽略；嵌套形态 {"user":{...},"profile":{...}} 同样被忽略。

### 3) /user/aff/transfer（唯一非支付入账端点）参数篡改测试
```
POST /api/v1/user/aff/transfer
Authorization: Bearer <JWT>
Content-Type: application/json

{"quota":999999,"amount":999999,"aff_quota":999999,"user_id":1}
```
判据：400 {"reason":"AFFILIATE_QUOTA_EMPTY","message":"no affiliate quota available to transfer"}——body 参数全被忽略，服务端只读本人 aff_quota（新账号=0）。需真实邀请付费用户才产生返利，无参数篡改面。

## 前端面旁证
SPA chunk（user-*.js）还原的用户级可写端点全集：PUT /user、PUT /user/password、/user/notify-email 系列（send-code/verify/toggle/DELETE）、/user/account-bindings 系列、GET /user/platform-quotas、GET /user/aff、POST /user/aff/transfer——无一接受 balance 类字段；全量 chunk grep 无任何 group-join/apply-group 类用户级路由（/groups/available 为只读，泄露完整分组配置：8 组含 rate_multiplier/日限额）。

## 证伪条件
若注册或资料更新存在未剥离的特权字段（如某别名 quota/concurrency 写入成功使 /auth/me 回显变化），本结论不成立。实测 8+ 字段 × 3 种形态（平铺/嵌套/别名）全部被剥。

## 失败常见原因
- 请求走了系统代理被 CF 拦（用 --noproxy 或 unset 代理变量直连）
- 限速 429（register 不限速可反复验证，但 PUT /user 建议拉长间隔）
- JWT 过期（401 INVALID_TOKEN 时先 /auth/refresh）