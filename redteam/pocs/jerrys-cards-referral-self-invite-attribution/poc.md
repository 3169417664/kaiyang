# jerrys.cards 邀请返佣自邀请 / 多账号校验缺失

## 结论口径
- 成立部分：**归属校验缺失**——自控账号互相邀请，注册即计入直属 referral，可无限复刻刷 referral 数/团队规模。
- 未成立部分：**资金影响**——2.5%/5% 佣金要求被邀请人真实购买或链上充值（页面标 `Counts as paid? no deposit`），纯注册无收益。
- 定级：low（逻辑缺陷，无直接资金损失）；报告里不要写成「佣金可套现」。

## 组件/指纹
- Django 风格表单站：`/auth/` → `/profile/`，返佣面板在 `/profile/` 与 `/inviter/apply/`。
- 注册页 `/reg/?ref=<code>`：隐藏域 `inv`、`captcha_nonce`、Cloudflare Turnstile（`cf-turnstile-response`）+ 自研算术图形码。
- 返佣文案关键字：`Referral System (2.5%)`、`Total referrals`、`Paid referrals x / 5`、`N issued · M used`、`Recent referrals`、`Referral earnings`。

## 复现步骤（原样）

### 1) A 登录态签发一次性邀请码
```http
GET /profile/ HTTP/1.1
Cookie: sessionid=<A会话>

POST /profile/ HTTP/1.1
Cookie: sessionid=<A会话>
Content-Type: application/x-www-form-urlencoded

csrfmiddlewaretoken=<token>&getInvite=
```
预期：`HTTP/1.1 302 Found`，`Location: /profile/`；随后 GET `/profile/` 出现
`Your Invitational code = <REDACTED>`

### 2) 确认 ref 被服务端采纳
```http
GET /reg/?ref=<CODE> HTTP/1.1        （匿名）
```
预期 200，HTML 内：
```html
<input name="inv" value="<CODE>">
```

### 3) 用该码注册自控账号 B（真浏览器）
```http
POST /reg/ HTTP/1.1
Content-Type: application/x-www-form-urlencoded

login=<B用户名>&password=<REDACTED>&captcha=<算术码解>&captcha_nonce=<nonce>&cf-turnstile-response=<有效token>&inv=<CODE>
```
预期：`302 Found, Location: /news/`，`Set-Cookie: sessionid=<B会话>`。

### 4) 回读归属
```http
GET /profile/ HTTP/1.1
Cookie: sessionid=<A会话>
```
→ `Referral System (2.5%)` / `Total referrals 1` / `Total profit 0.00$`（注册前为 0）

```http
GET /inviter/apply/ HTTP/1.1
Cookie: sessionid=<A会话>
```
→ `Total referrals 1` / `Paid referrals 0 / 5` / `2 issued · 1 used` /
`Recent referrals: <B用户名> <ts> active` / `Counts as paid? no deposit`（活动码已自动轮换成新码）

## 判据
1. 注册成功即计数 +1，且明细里出现 B，未出现任何审核/拒绝 → 自邀请防护缺失。
2. `Paid referrals` 与 `Referral earnings` 仍为 0 → 佣金前置未被绕过，只报归属缺陷。
3. 复测时注意：邀请码单次有效、用后自动轮换；`issued/used` 计数会累计，不要误读成新码仍在复用。

## 环境注意
- Turnstile token 一次性 + 算术图形码 → 必须 Playwright/Chromium headful（Xvfb）跑真实浏览器，脚本直连会在注册环节卡住。
- 固定代理出口；换 IP 会让登录态失效，POST `/profile/` 直接回登录页。
- 站点仅支持 BTC/LTC 链上充值，B 无余额即无法触发佣金，不要为验证佣金转入真实资金。