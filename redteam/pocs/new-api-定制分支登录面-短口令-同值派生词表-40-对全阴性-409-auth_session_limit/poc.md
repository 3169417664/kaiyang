## 实测矩阵（40 对，全阴性）

| 账号 | 口令 | 结果 |
|---|---|---|
| admin | admin / 123456 / admin888 / v6k.top / v6k2026 / admin123 / 123123 / v6k888 | 8/8 DENY |
| root | 同上 8 个 | 8/8 DENY |
| v6k | 同上 8 个 | 8/8 DENY |
| v6kadmin | 同上 8 个 | 8/8 DENY |
| administrator | 同上 8 个 | 8/8 DENY |

回显逐字节一致：`{"message":"Username or password is incorrect, or user has been banned","success":false}`

## 三条鉴权语义（比词表更重要）

1. **409 AUTH_SESSION_LIMIT = 口令正确**。`POST /api/user/login {"username":"youdianwenhua","password":"youdianwenhua123"}` → `409 {"code":"AUTH_SESSION_LIMIT","message":"Conflict"}`。所以「只认 200+access_token」的脚本会漏掉正确口令。
2. **429 RATE_LIMITED 是 IP 级**，单出口连打 4 次登录仍未触发；按出口轮换即可无限规避。
3. **无账号级锁定**：admin 累计 23 次失败后第 24/25 次仍 HTTP 200 同一文案。

## 结论边界
短口令/同值派生（含 <8 位）这一输入空间在该站不命中；证伪条件：出现新的管理语义账号名、或运营方暴露 <8 位口令线索、或站点改为差异化登录回显、或开启找回密码通道。