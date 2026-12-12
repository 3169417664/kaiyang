# dujiaoka /create-order：Cloudflare Turnstile token 未做一次性绑定，可跨多次建单复用

> 互补条目：如何用有头 Chromium 稳定签出真 token，见库内 `turnstile-headful-realclick-modal-backdrop-token-730`。本条针对 **token 复用侧**：签一次票，多次使用。

## 前置条件
- 本机 Linux + `/usr/bin/xvfb-run` + `/snap/bin/chromium`（有头）+ Playwright（python3）。
- 自控一次性邮箱（如 mailinator），**不付款**，仅建未付自控单。
- 零 Cookie 起手；全程直连、零代理、串行。

## 判据（缺一即误判）
- 同一 794 字符 token、不重新签票，间隔数秒后第二发 POST /create-order **仍被采信**：无「人机验证未通过/已过期」文案，且能穿过人机层到达后续业务分支（本例带 coupon_code 直达券校验分支回「优惠码不存在」）。
- 反之若第二发回「人机验证未通过/已过期」，则 token 有一次性绑定，本条不成立。

## 复现步骤

### 1) 入口确认（含对照）
```
GET https://<target>/buy/4   （Chromium 有头，viewport 1366x900，桌面 UA）
```
→ 200，页面含 `<input type="text" id="coupon" name="coupon_code">`、`name="_token"`、`.cf-turnstile[data-sitekey=...]`。
对照：`/buy/73` 无 coupon input（0 次出现），说明券输入框按 gid 渲染。

### 2) 签票（必须先滚入视口）
- JS：`document.querySelector('.cf-turnstile').scrollIntoView({block:'center'})`，等 widget 内出现 `challenges.cloudflare.com` iframe（不滚入视口则 cf iframe 数=0，等 50s 也签不出）。
- `mouse.move` ×3 + `mouse.click`（中心偏左约 30px），轮询 `window.turnstile.getResponse()`。
→ 拿到 token_len=794 的真 token；同页 `_token` 一并取出。

### 3) 第 1 次使用该 token：建单成功
```
POST https://<target>/create-order
Content-Type: application/x-www-form-urlencoded

_token=<页面token>&gid=4&email=<自控邮箱>&search_pwd=<口令>&payway=2&cf-turnstile-response=<794字符token>&by_amount=1
```
→ HTTP 302 Location=https://<target>/bill/<订单号>；跟随后 200；`GET /detail-order-sn/<订单号>` → 200，订单状态=待支付。

### 4) 第 2 次使用同一 token：仍被采信（决定性）
- 间隔约 3.6s，**同一会话、同一 token、不重新签票**。
```
POST https://<target>/create-order
（同上，额外加 coupon_code=ZZQ9X7K2MV）
```
→ HTTP 200，停在 /create-order（未 302），正文含「优惠码不存在」；**无**「人机验证未通过/已过期」文案。

两发均无此人机失败文案 ⇒ 第二发 token 仍被 siteverify 采信 ⇒ token 未做一次性消费绑定。

## 影响
「逐发重签票」这一自动化成本归零：自动化脚本签一次票即可多次建单/试探券校验等后续分支，绕过人机闸门的频率限制意义被削弱。

## 失败常见原因
- **未滚入视口**：widget 在但 cf iframe 数=0，等再久也签不出票 → 先 scrollIntoView。
- **第二发重新签了票**：判据必须是"同 token 不重签"；重签拿到新 token 被采信是正常行为，不能证明复用。
- **把券校验失败当成人机失败**：要逐字比对文案——人机失败文案是「人机验证未通过/已过期」，券校验失败是「优惠码不存在」，两者不要混淆。
- **代理/TLS 问题**：走本地 MitM 代理易出现假阴性，直连源站。