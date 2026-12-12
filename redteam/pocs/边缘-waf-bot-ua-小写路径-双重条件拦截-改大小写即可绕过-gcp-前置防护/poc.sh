## 判据
- 403 响应体是几十~几百字节的静态 HTML（无 Via / X-Powered-By），而改成大小写后出现 `X-Powered-By: Express` / JSON 业务错误 → 边缘与后端两层可区分。
- 同一小写路径：curl 默认 UA → 403；空 UA 或浏览器 UA → 401，则 403 是「bot UA + 路径字面量」双条件，不是纯路径黑名单。
- `/AUTH/...` 返回 `service rules for the path non-existent` 说明服务前缀大小写敏感，只能改前缀之后的段。

## 实测（api.gcbuying.com, 2026-11-11）
- python-requests UA: `/auth/login` 403(134B)；`/auth/LOGIN` 401 {"message":"Unauthorized"}
- 空 UA / Chrome UA + 小写路径：401（不触发）
- `/auth/users/REGISTER`、`/auth/USERS/REGISTER`、`/auth/users/Register` → 400 业务 DTO 校验
- 40 次并发大写登录：0 次 403，0 次 429（x-ratelimit 100/min 按 IP，可换出口 IP 重置）

## 坑
- 只在被该规则命中的出口 IP/UA 组合上复现；浏览器 UA 下小写路径本来就通，别据此判断漏洞已修。
- 账号级锁定（实测 5 次失败 / 5 分钟）仍会限制喷洒，且二次因子（邮件 OTP/TOTP）会挡住拿到 token。