# New API 定制站（无限星河 / infistar.cc 类）注册链：阿里云 PUZZLE 程序化通过 → 任意邮箱发码 → 免 captcha 建号

## 结论
注册防自动化链有三处缺口，串起来即「无人值守建号 + 对任意邮箱投递验证码」：
1. 注册页阿里云验证码 2.0 回落到 **PUZZLE 滑动拼图**（scene 可从 `#captcha-config` 的 data-scene 取，本场景实测 `mgx8ebzv`），可完全脚本化通过，SDK 会交出完整 `captchaVerifyParam`；
2. 服务端 `GET /api/verification` 直接采信前端交出的这个 param 当人机校验，并向**请求里指定的任意邮箱**发码；
3. `POST /api/user/register` **完全不校验 captcha**，只要邮箱 + 收到的验证码就能建号。

影响面：注册接口防护验证、对任意邮箱发验证码（邮件骚扰/成本滥用）、为邀请返佣类逻辑批量造号。
权限面：只产出 `role=1 group=default` 普通账号，**不等于**管理后台/数据库/服务器权限（边界见末节）。

## 前置条件
- 能直连源站。平台记录代理对本站常 502/改写响应，用：
  `curl -sk --noproxy '*' --resolve <host>:443:<源站IP> https://<host>/...`
- 真实 Chromium（headless 可）+ Playwright；UA 用普通桌面 Chrome —— **HeadlessChrome UA 会被阿里云边缘 403**。
- 一个可收信的一次性邮箱（mail.tm/euploading 类）。

## 步骤 1：触发滑块并抓图
打开 `https://<host>/register`，用 `add_init_script` 包装 `window.initAliyunCaptcha`，记录 `captchaVerifyCallback` / `success` / `fail` 的入参；填 email/username/password 后点击 `#aliyunCaptcha-captcha-body` 触发 PUZZLE。

DOM 基线（本场景实测）：
- `#aliyunCaptcha-img` 背景图 naturalWidth=296，展示宽 300
- `#aliyunCaptcha-puzzle` 拼图 naturalWidth=52，展示宽 52
- `#aliyunCaptcha-sliding-slider` 40x40

## 步骤 2：定位缺口 + 精确落位
- 定位用「背景白化孔洞形状」三法（形状 NCC / Sobel 边界峰 / 白化 IoU），互差 ≤2px 才采用。
  **不要用 RGB 内容匹配**：拼图不是孔洞内容的拷贝。
- 坐标映射（本 scene 实测）：
  - 孔洞屏幕 x：`x * 300/296`
  - 拼图左边界偏移 2px → `L = x * 300/296 - 2`
  - 滑块位移关系：`piece.left = f(s) = s*(3s+65)/845`（f(0)=0，f(260)=260）
  - 反解整数滑块位：`k = argmin_k |f(k) - L|, k ∈ [0,260]`
  - **换站点/换 scene 必须重新标定 f(s)**，不要直接套 845。
- 轨迹：`mouse.down` → 停 90~200ms → **3~6 步、总时长约 120ms 的跳变式移动** → 读 `puzzle.style.left` 闭环微调（±4px）→ 停 250~550ms → `mouse.up`。
- 判据：松手后 SDK 回调 `captchaVerifyCallback`，入参 `captchaVerifyParam` 含 sceneId / certifyId / deviceToken / data（约 1970~2042B）。
  `success` 回调不触发属正常（定制站用 callback 而非 success）。

实测三次落位误差 +0.54 / -0.27 / -0.05 px，三次全部拿到 param。

## 步骤 3：用 param 触发任意邮箱发码
```
GET https://<host>/api/verification?email=<任意邮箱>&captcha=<urlencode(captchaVerifyParam)>
→ HTTP/2 200 {"message":"","success":true}
```
随后该邮箱收到 `noreply@notify.<domain>` 的「Email Verification Code」（6 位十六进制）。

## 步骤 4：免 captcha 建号
```
POST https://<host>/api/user/register
Content-Type: application/json

{"username":"<user>",
 "password":"<REDACTED>",
 "password2":"<REDACTED>",
 "email":"<任意邮箱>",
 "verification_code":"<邮件里的码>"}

→ 200 {"success":true,...,"id":<uid>,"role":1,"group":"default","access_token":"<REDACTED>"}
```
注意：**该请求不带任何 captcha 字段也成功** —— 注册端点自身不做人机校验。

## 步骤 5：验活
```
GET https://<host>/api/user/self
Authorization: Bearer <access_token>

→ 200 {"id":<uid>,"role":1,"group":"default","quota":500000,"email":"<邮箱>"}
```

## 判据速查
- 滑块过：`captchaVerifyCallback` 被调且 param 长度 ~1.9–2.1KB；若直接打官方 VerifyCaptchaV3 则看 `Result.VerifyCode=T001`。
- 发码过：`/api/verification` 200 `success:true`，且邮箱真收到码。
- 建号过：register 200 返回 `access_token` + `role=1`，再打 `/api/user/self` 200 即闭环。

## 失败常见原因（对照表）
| 现象 | 原因 |
|---|---|
| 位置看着准但 F001/F015 | 轨迹太「自然」。同 scene 实测 55~130 步 / 1~1.5s（含悬停/过冲）恒失败；改 3~6 步 ≈120ms |
| 一直 F001 | f(s) 未标定 / 忘了 296→300 缩放 / x0 取错 / 用了 RGB 内容匹配 |
| 边缘 403 或 1010 | UA 是 HeadlessChrome；换桌面 Chrome UA + 真实 Chrome |
| 滑块弹窗不弹 | 上一轮失败后提交按钮 disabled + 全屏 `#aliyunCaptcha-mask`；必须整页重载，不能页内重试 |
| register 报验证码错误 | 码已失效；发码与建号是两次独立请求，重走步骤 3、4 |

完整的滑块通用脚本见库内条目 `aliyun-captcha-puzzle-whiten-ncc-jumpy-drag-bypass`（改 PORTAL/SCENE 即可平移）。

## 权限边界（同一实测账号复核，勿过度定级）
role=1 身份只能触达自身资源：`/api/user/self`、`/api/token/`、`/api/subscription/self`、`/api/user/topup/self`、`/api/audit/self` 可用。
管理面全部 403 `AUTH_INSUFFICIENT_PRIVILEGE`：`/api/user/dashboard`、`/api/user/?p=0`、`/api/user/aff`、`/api/channel/`、`/api/log/`、`/api/option/`、`/api/redemption/`、`/api/group/`、`/api/vendors/`、`/api/models/`、`/api/system-task/*` 等。
`PUT /api/user/self` 传 `role:10` / `quota` / `group` 均不生效（仅 display_name 可改）；`POST /api/setup` 返回 already initialized。
→ 本链条的价值在「反自动化失效 + 任意邮箱发码 + 批量造号」，不要据此报管理后台或服务器权限。

## 附带观测：自建令牌改 group 走订阅通道（未单独立案）
同一 role=1 账号建 sk- 令牌后，`PUT /api/token/` 全量 body 把 `group` 改为供货目录（匿名 `/api/supply_groups`）中 `kind=subscription_main` 的订阅通道（如 `xai-subscription`），`/v1/models` 即暴露并成功调用 grok-4.x；`/api/log/self` 记录 `group_ratio=0.201339`、`quota=94` vs `official_quota=3121`（实付约 3.01%，≈33 倍价差）。
**反面证据**：`/api/user/self/groups` 同样把该组列为用户可选；若业务上全部组本就作为价格档位对所有人开放，则属设计内而非漏洞 —— 定级前必须业务确认。
