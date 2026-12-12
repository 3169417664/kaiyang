# RuoYi-Vue-Plus 登录锁定「原始用户名分桶」绕过

## 原理

RuoYi-Vue-Plus 的登录失败计数在 `AuthController` / `SysLoginService` 侧用
**请求里提交的 username 原始字符串** 直接拼 Redis 键，类似：

```
login:fail:<原始 username>   →  INCR，达到阈值后 EXPIRE 600s，返回
                                "Password input error N times, account locked for 10 minutes"
```

而账号查询走 MyBatis + MySQL，字段 collation 为 `utf8mb4_0900_ai_ci`：

- 大小写不敏感（ai = accent insensitive，ci = case insensitive）
- 重音不敏感（á == a，ü == u）
- 全角/半角等价（ａ == a）
- NO PAD，但 U+200B 零宽空格在比较时被忽略

于是出现口径错位：

| 层 | 用的串 | 结果 |
|---|---|---|
| 计数键（Redis） | 原始提交串 | `admin` 与 `admiN` 是两个键 |
| 账号查询（MySQL） | collation 归一后 | 两者都命中同一行 `sys_user.user_name = 'admin'` |

一个管理员账号 → 无限多个独立计数桶 → 5 次锁定被摊薄到「5 × 变体数」次。

## 复现步骤

1. `GET /prod-api/auth/code` 确认 `captchaEnabled=false`。
2. 从入口 bundle 取 RSA 公钥/私钥 + `clientId`（见 id=1688 / id=152）。
3. 用 `admin` 连发 5 次错口令，观察 `Password input error 1..5 times` →
   第 5 次转 `account locked for 10 minutes`（**基线，必须做**）。
4. 立刻改用 `admiN` 发一次错口令 → 必须回 `Password input error 1 times`。
5. 依次 `Admin` / `ADMIN` / `ádmin` / `ａｄｍｉｎ` / `adm\u200bin` 验证各自从 1 起算。
6. 阴性对照：`admin `（尾空格）与 ` admin`（首空格）应回 `does not exist`
   —— 说明 NO PAD 生效，可用变体集合是「collation 等价类」而不是任意乱改串。
7. 每桶 4 次预算，轮转下去即等于对该账号的口令空间做了无锁定校验。

## 判据

```
Password input error 1 times        ← 新桶（绕过成立）
Password input error 5 times, account locked for 10 minutes  ← 该桶用尽，换变体
Sorry, your account: X does not exist                        ← 串不在等价集内
{"code":403,"msg":"没有访问权限，请联系管理员授权"}           ← 加密契约不对
```

## 结论边界

- 变体必须落在同一 collation 等价类内，否则不命中账号。
- 若目标已改为按 `userId` 或 `username.toLowerCase()` 归一后做键，本打法失效。
- 锁定阈值与时长可被 `sys_config` 改（默认 5 次 / 10 分钟），打之前先测出真实阈值。