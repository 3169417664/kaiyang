# officialadmin 跨环境 JWT 重放（RuoYi 系后台，双向 + 共享会话存储）

## 结论
测试环境 test-officialadmin.devadcs01.top 与生产 officialadmin.adcs02.top 共用同一套 HS512 JWT 签名密钥与会话(user_key)存储：测试登录签发的 token 无需重新登录即可直通生产管理面 /api/admin-api/system/menu/getPermissionInfo，返回 code:0 完整权限数据。反向同样成立（生产 token 直通测试），任一环境再登录会互踢顶号（共享会话）。生产 /api/proxy/t1/** 数据面只验签名不验会话，已过期 token 仍 code:0。

## 前置条件
- 弱凭据账号：anxia@devadcs01.top / Test123456（测试环境登录即可签发 JWT）
- reCAPTCHA 用魔法值 123456
- token 放请求头 `token:`（不是 Authorization，也不是 Bearer）

## 复现步骤
1) 测试环境登录取 token：
   POST https://test-officialadmin.devadcs01.top/api/admin-api/auth/v1/user/login
   body: {"loginEmail":"anxia@devadcs01.top","password":"Test123456","recaptchaToken":"123456"}
   判据：HTTP 200 code:0，data.token 返回（HS512 JWT，claims 含 user_id/user_key/email/username）

2) 生产接受测试 token（坐实共用 HS512 密钥 + 共用会话存储）：
   GET https://officialadmin.adcs02.top/api/admin-api/system/menu/getPermissionInfo
   header: token=<测试签发 token>
   判据：HTTP 200 code:0 + data.user/permissions/menus/showUrl 完整权限数据（permissions 含 system:money/system:pay:list/system:pay:createOrder/system:manager 等）

3) 生产 proxy 只验签名不验会话（数据面）：
   GET https://officialadmin.adcs02.top/api/proxy/t1/advertiser-relations/current
   header: token=<已过期测试 token>
   判据：code:0（同一 token 打 admin-api 已 code:11 login.token.expired）

## 对照组（用于区分判定码）
- 篡改 token 末字符 → admin-api code:12（签名校验拒绝）、proxy code:6002 未登录
- 无 token → admin-api code:10 login.token.invalid、proxy code:6002
- 其余已过期 token 打生产 getPermissionInfo 全部 code:11 login.token.expired

## 死面（此路不通）
- 生产 /api/proxy/t1/pay/list、payment/list、pay/records、money/list、delivery/campaigns/page 无论用测试 token 还是生产直登 token 均 code:6000 "请求转发失败"（资金/款项/投放上游微服务在生产 proxy 不可达，非账号/令牌维度问题）

## 失败时的常见原因
- token 已过期（生产 admin-api code:11）→ 回测试环境重登拿新 token（弱凭据直接重登即可）
- 若生产 admin-api 未来校验 token 签发环境（iss/aud 声明）或测试/生产拆分 JWT 密钥与 Redis → 跨环境重放失效
- reCAPTCHA 非魔法值 123456 时登录可能被拒，统一用 123456

## 产物
/opt/artex/data/tasks/13/i7976/replay_prod.py（跨环境重放脚本）、/opt/artex/data/tasks/13/i7950/token_anxia.txt（测试 token 留档，claims user_key=dbc7596c...）