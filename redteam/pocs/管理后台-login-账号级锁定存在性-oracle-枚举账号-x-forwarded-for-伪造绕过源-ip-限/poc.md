# 管理后台认证：login 账号级锁定存在性 oracle + X-Forwarded-For 伪造绕过源 IP 限速

## 原理（两个独立判据）
1. login 的锁定按【账号】计数：真实账号连续 3 次失败即锁定 15 分钟，第 4 次失败起
   返回 403 "Too many failed login attempts. Please try again in 15 minutes, or reset
   your password."；不存在的账号无论错多少次恒为 401 "Invalid credentials"。
   403 只出现在真实账号上 ⇒ 账号存在性 oracle #2。
2. 服务端限速按【源 IP】计数且信任 X-Forwarded-For：login 5/min、forgot-password
   3/min、reset 10/min，额度见响应头 x-ratelimit-*。换一个 XFF = 换一个独立计数器。

## 前置条件
- 匿名可达 /api/v1/admin/auth/{login,forgot-password,reset-password}。
- 服务端信任 XFF（先用下面对照法验证；不信任则限速绕过不成立）。

## 步骤与判据
### 1) 登录锁定 oracle
对每个候选邮箱打 4 次错误密码（每请求换随机 XFF，避免 IP 限速干扰判据）：
POST /api/v1/admin/auth/login  {"email":"<候选>","password":"wrongpass"}
- 恒 401 {"message":"Invalid credentials"} ⇒ 账号不存在
- 第 4 次起 403 {"message":"Too many failed login attempts...15 minutes..."} ⇒ 账号存在
注意：每个真实账号枚举一次就烧掉 15 分钟锁窗口——只对值得确认的候选用；
要保留后续利用的账号（如 admin@）优先用判据 3 确认。

### 2) XFF 绕限速对照法（先验证再提速）
同一 XFF 连发 → x-ratelimit-remaining 逐次递减（forgot 3/min：2→1；login 5/min：4→3）；
换随机 XFF → remaining 重置回满 ⇒ XFF 被信任，绕过成立。
之后每请求一个随机 XFF（如 10.x.y.z）即可全速跑，替代"sleep ≥21s 慢跑"策略
（本条升级 kb id 687 的限速对策）。

### 3) forgot-password 201/404 oracle（交叉确认）
POST /api/v1/admin/auth/forgot-password {"email":"<候选>"}
201 "Reset password link sent successfully"=存在 / 404 "Email not found"=不存在。
完整方法见 kb id 687。实测 56 个常见角色邮箱仅 admin@<域> 命中 201。

## 失败时的常见原因
- 换 XFF 后 remaining 不重置：服务端取 TCP 对端 IP（代理/网关后 real_ip），XFF 不被信任；
  依次试 X-Real-IP / True-Client-IP / CF-Connecting-IP，都不行则回到限速内慢跑。
- 两类账号都 403 / 都 401：锁定按 IP 计数或响应统一防枚举 ⇒ 改用判据 3。
- 候选账号被锁后 15 分钟内 oracle 失真（403 常驻）：换下一候选或等解锁，勿记为"存在"。
- 429/HTML 页 = 限速或网关干扰，判据失效，不得记录为"不存在"。