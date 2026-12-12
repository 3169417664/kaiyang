# 弱凭据命中「管理员邮箱」但实为普通诱饵账号 —— 判别与收口流程

## 原理
管理员邮箱（admin@域名、root@域名等）常被前人测试注册占用，弱口令命中后登录成功≠管理员接管。必须用 /auth/me 与 admin 端点做角色判别，防止把诱饵命中误报为高危。

## 前置条件
- 目标有 /api/v1/auth/login JSON 登录（sub2api 系）
- Chrome UA（CDN guard 要求）
- 站点限速紧：慢跑 3.5s/请求；login 429 可用 /api/v1/auth/refresh 换 token（KB#526）
- 口令字典：域派生 131 条（KB#480 打法）× 常见管理邮箱 5 个

## 复现步骤与判据
1) POST /api/v1/auth/login {"email":"admin@<domain>","password":"<域派生弱口令>"} → HTTP 200 + data.access_token 且 JWT claims role=user（不是 role=admin）= 弱口令有效但角色存疑。
2) GET /api/v1/auth/me (Authorization: Bearer <token>) → 看 role/balance/total_recharged。role=user 且 balance=0、created_at 很新 → 大概率是前人注册的普通账号（测试残留），非管理员。
3) GET /api/v1/admin/users?page=1&page_size=3 → 403 {"code":"FORBIDDEN","message":"Admin access required"} = admin RBAC 拦死，接管不成立，此线收口。
4) GET /api/v1/keys → 名下若只有 quota=0 的他人测试 key（命名如 ma-test / *-idor-*），进一步佐证是诱饵账号。

## 本例实测结果（2026-11-11 01:0x +08，Windows Git Bash python3 requests）
- POST /api/v1/auth/login {"email":"admin@hema.beer","password":"Admin@123"} → 200，user_id=332, role=user
- GET /api/v1/auth/me → {"id":332,"role":"user","balance":0,"frozen_balance":0,"total_recharged":0,"created_at":"2026-10-30T16:28:15Z"}（注册仅 10 余天，前人 IDOR 测试残留）
- GET /api/v1/admin/users → 403 Admin access required
- /api/v1/keys → id=1000723 (ma-test)、id=1000337 (victim-332-idor-...)，均 quota=0
- 结论：admin@hema.beer/Admin@123 是有效弱凭据但属普通账号，管理员接管证否。131 口令 × 5 邮箱域派生爆破无 admin 命中。

## 失败/误判常见原因
- 只看登录 200 就报「管理员弱口令」：必须查 /auth/me 的 role 字段再定性。
- 429 限速误判为凭据错误：拉长间隔或走 refresh 换 token 后再测。
- 名下有 key ≠ 有余额：quota=0 的 key 打 /v1/chat/completions 仍 403 INSUFFICIENT_BALANCE。

## 修复建议
admin@ 前缀邮箱即使普通账号也建议强制改密/清理测试残留账号。

## 关联
- 支付回调伪造线收口见 KB#536（三变体全 400 verify failed）。
- 本任务「有余额 key」全部非付费路径证否：支付伪造/管理员/返利（需真实付费）/redeem/组切换。