## 目标
https://mozhenzhen.com (Next.js 前端 + FastAPI /api/mzz)
POST /api/mzz/auth/account/login  body: {"account","password","captcha_verify_param"}

## 关键结论（2026-11-19 实测，34 发全阴性）
1. admin / administrator / service → HTTP 400 {"detail":"该账号不可注册，请换一个账号"}
   - 该分支先于验证码校验：用已消费（必失效）的 captcha token 提交仍返回此 400。
   - 与口令无关（6 个不同口令样本全同），故这些名字无法经此端点登录，密码猜测无意义。
2. root / operator / manager / support / mzzadmin / admin1 / root1 → HTTP 401 {"detail":"账号或密码不正确"}
3. 账号格式：4-32 位字母/数字/下划线/短横线且至少含一个字母；中文名 → 400，3 位 → 422 string_too_short min_length=4。
4. captcha：阿里云滑块 scene=1newdijy 可脚本化通过（xvfb-run + playwright，headless=false 需 Xvfb，约 10-20s/次）；token 单次有效，复用第二次 → 400「安全验证未通过，请重新完成滑块验证」。
5. 无限速锁定观测：root 累计第 5 次失败仍 401，未出现 429（失败跨约 24 分钟、间隔≥12s）。
6. 管理语义面：/api/mzz/admin/* 10 条恒 404 22B（与随机路由同型），匿名 vs 791 会话逐字节相同 ⇒ 公开 API 无管理数据面。

## 已试账号×口令（节选）
admin: admin123, 12345678, Mozhenzhen@2024, Zz9!Qw2#Lm4$, Wrong123x(已消费token)
administrator: admin123, password, Admin@2024
root: admin123, 12345678, Mozhenzhen@2024, mzz123456, 123456789
operator: admin123, password, Admin@2024, Admin@123
manager: admin123, password, Mozhenzhen@2024, mzz123456
support/admin1/root1/mzzadmin/qzprobe5510: admin123 / Wrong123x

## 复用建议
- 别再对 admin/administrator/service 做口令喷洒（结构性不可登录）。
- 若继续 goal=后台权限，应换维度：内部/回环管理面（SSRF）、独立 admin 子域/系统，而非公开账号登录口令。