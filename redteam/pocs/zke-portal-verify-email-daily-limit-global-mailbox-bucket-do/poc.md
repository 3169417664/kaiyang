# zke 客服门户 /api/public/verify-email/send 每日每邮箱上限：全局按目标邮箱计数 + 点变体绕过

## 组件 / 入口
- 主入口：`POST https://chat.zke.com/api/public/verify-email/send`
- 同接口同后端另两个宿主：`https://support.zke.com/api/public/verify-email/send`、`https://monday.zke.com/api/public/verify-email/send`
- 前端静态键（`iportalsender1/chunks2/chat/SecurityTab-BeDg-Wgs.js`）：`limit_verify_per_email_daily ?? 5`（界面文案「单邮箱每日发码上限」），另有 `limit_verify_global_hourly`
- 人机门：Cloudflare Turnstile，sitekey `0x4AAAAAADwGeEy_tEAn6ALq`；外加自研 PoW：`GET /api/public/security/challenge?t=<ms>` → `{"salt":"…","token":"…","difficulty":16}`，本地解 nonce
- 三个 purpose：`CUSTOMER_LOGIN`（登录页）、`TICKET_SUBMIT`（工单页）、`CHAT_START`（客服页）

## 前置
- 目标 443 可达；Xvfb + headful Chromium/Playwright 现铸 Turnstile（`challenges.cloudflare.com` 必须绕过中间代理直连，否则 widget WebSocket 被掐断铸不出票）
- 一个自控一次性邮箱；**不要对真实用户发码**
- 执行机有系统/记录代理时：requests `trust_env=False`、curl `--noproxy '*'`
- 验证 IP 无关性时用平台 proxy_pool 轮换出口，并逐档用 `api.ipify.org` 核实

## 请求
1) 取 PoW 挑战
```
GET /api/public/security/challenge?t=<ms>
→ 200 {"salt":"…","token":"…","difficulty":16}
```
2) 解 PoW 得 nonce、铸 Turnstile，然后发码
```
POST /api/public/verify-email/send
Content-Type: application/json

{
  "email": "<自控邮箱>",
  "language": "en_US",
  "purpose": "CUSTOMER_LOGIN",      // 或 TICKET_SUBMIT / CHAT_START
  "captcha_token": "<真 Turnstile>",
  "captcha_code": "",
  "fingerprint": "<随机 hex>",
  "pow_payload": {"token": "<challenge.token>", "nonce": <nonce>},
  "_render_ts": "<ms>"
}
```
每次请求换新 Turnstile + 新 PoW + 新 fingerprint，串行间隔 ≥65s。

## 判据
- 同日同地址：前 5 次 `200 {"success":true}`，第 6 次 `429 {"message":"Daily verification code limit reached for this email address."}`，收件箱实收恰 5 封官方验证码 ⇒ **N=5**
- 换真实出口 IP（多节点）、换宿主（chat/support/monday）、换 purpose（三值）、换 fingerprint 后仍 429 且零投递 ⇒ **桶只按目标邮箱全局计数**
- 受害者本人按正常登录/建单/客服流程发码同样 429 ⇒ 匿名第三方可锁死其当日 OTP 能力
- 设备级限流：`403 {"message":"Too many verification code requests from this device."}` 按客户端自报 fingerprint 计数，轮换 fingerprint 即恢复 200 ⇒ 不构成成本阻挡（单发约 1 分钟）
- 计数发生在 captcha 之后：伪造 captcha → 400（`captcha 失败`），因此每日桶只能被真 Turnstile 触达

## 关键补充：桶键不做点(dot)归一化
- 已归一化（同桶）：前后空格（trim）、局部/全大写、plus 标签（`a+X@d` ≡ `a@d`）
- 未归一化（新桶）：地址中的点。对已封顶的自控地址 `zkotpXXXX@fexpost.com`：
  - `zko.tpXXXX@fexpost.com` → `200 {"success":true}`，tempmail.plus 实收官方验证码；同址再发第 2 封仍 200 并再收 1 封
  - `zkotp.XXXX@fexpost.com` → `200 {"success":true}`，实收
  - 精确地址仍 429，且原桶计数未被消耗
- 含义：每日上限可按「点位置 × 点数量」无限分桶。对忽略点的收件方（Gmail 等），等价于对同一物理 inbox 无上限投递官方域验证码邮件；对不忽略点的收件方，原邮箱桶仍可被匿名打满造成 DoS。
- 平台侧身份对照：把点变体收到的码提交 `POST /api/public/verify-email/check {"email":"<精确地址>","code":"<变体收到的码>","purpose":"CUSTOMER_LOGIN"}` → `400 {"message":"Invalid or expired code"}`，即平台把点变体当另一身份；「同一 inbox」取决于收件方 provider 是否忽略点。

## 证伪条件（任一成立即推翻）
- 429 后换出口 / 换宿主 / 换 purpose 变 200 ⇒ 桶含 IP / 宿主 / 用途
- 换 fingerprint 后旧计数不生效 ⇒ 桶含设备指纹
- 封顶后仍收到邮件 ⇒ 未真正阻断
- 点变体返回 429 ⇒ 服务端实际做了点归一化

## 影响
匿名即可耗尽任意注册邮箱当日发码配额（邮箱 OTP 登录、工单提交、客服会话全部阻断，零投递），并对忽略点的邮箱域形成无上限官方验证码投递面。