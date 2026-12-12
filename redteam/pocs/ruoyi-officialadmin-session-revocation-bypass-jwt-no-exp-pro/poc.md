# RuoYi 系 officialadmin 后台会话吊销绕过（token 永久有效）

## 机理
- 登录 JWT = HS512 无 exp/iat 声明，claims 仅 {user_id, user_key, email, username}。时间过期只能靠服务端 user_key 会话状态（Redis）。
- `/api/admin-api/**` 校验 user_key 会话：过期/被顶 → code:11 login.token.expired；篡改 → code:12。
- `/api/proxy/t1/**` 只校验 HS512 签名、不校验会话：过期/被顶/登出 token 仍 code:0；篡改 → code:6002 未登录。
- `/api/logout` 无操作：返回 code:0 但不吊销会话。

## 利用
1. 登录取 token（弱凭据 + reCAPTCHA 魔法值 123456）：
```
POST /api/admin-api/auth/v1/user/login
{"loginEmail":"anxia@devadcs01.top","password":"Test123456","recaptchaToken":"123456"}
→ {"code":0,"data":{"token":"eyJhbGciOiJIUzUxMiJ9...."}}
```
2. token 放 `token` 头（非 Authorization）。admin-api 过期（~2min TTL）后，同 token 在 proxy 数据面仍 code:0 永久可用。
3. 数据面端点（GET，token 头）：/api/proxy/t1/advertiser-relations/current、/api/proxy/t1/advertiser-applications/current；POST {pageNum,pageSize}：/api/proxy/t1/delivery/campaigns/page；GET /api/proxy/t1/rtb/dict/tree（上游宕返 8102）。
4. 持久入口脚本见 usage。

## 边界
- 门户账号 daliang/anxia/waka 权限天花板=广告主门户级（system:money/pay:list/adSupermarket/manager），无运维面（system/user/list 404）。
- 无服务器执行权限；本漏洞实际影响=数据面 token 永久有效（泄露/被吊销 token 永不过期）。
- rtb/materials/*、system/* 经 proxy 返 6000 转发失败（网关无该路由）。