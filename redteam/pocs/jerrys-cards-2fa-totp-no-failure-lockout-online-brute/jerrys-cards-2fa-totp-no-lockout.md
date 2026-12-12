# 2FA（第二步 TOTP）无失败计数/无限速 → 持口令者在线强度验证第二因素

> 适用：登录分两段（口令页 → 2FA 页），2FA 页对错误码只回固定错误文案，不做计数、不锁定、不限制频率、不挂人机校验。
> 本例为 Django 风格表单：`/auth/`（口令 + 算术图形码 + Cloudflare Turnstile）→ `/auth/2fa/`，设置页 `/profile/`。
> 注意：本条**不是**"2FA 可绕过"，门禁本身有效；胜在第二因素可被无限次在线猜解 + 安全策略可被单方面降级。相关但不同的条目：登录口令阶段无锁定（JeecgBoot 系）、其他产品的 2FA 零频控（MemberSite 系）。

## 0. 前置条件
- 已知目标账号口令；能在真实浏览器（Playwright 等）里过一次算术图形码与 Turnstile —— Turnstile 一次一 token，必须在浏览器上下文签发，脚本 fetch 会被打回登录页。
- 目标账号已启用 TOTP 2FA。**只在自己的专用测试账号上启用**（`/profile/` 自助开启），不要碰他人账号。
- 固定出口 IP（代理池 auto_off 或 pin），同一账号多处登录会顶掉 sessionid。
- 每一发都要带当前页面的 `csrfmiddlewaretoken`（Django 表单，从 `/auth/2fa/` HTML 里取）。

## 1. 过密码阶段，拿 pending 会话
```http
POST /auth/ HTTP/1.1
Host: <target>
Content-Type: application/x-www-form-urlencoded
Cookie: csrftoken=<csrf_cookie>

csrfmiddlewaretoken=<csrf>&login=<user>&password=<pass>&captcha=<算术码答案>&captcha_nonce=<nonce>&cf-turnstile-response=<token>
```
判据：`200`，落地 `/auth/2fa/`（2FA Verify 表单），`Set-Cookie` 下发新的 `sessionid`（处于待验证状态）。

## 2. 门禁基线（先证明 2FA 不是摆设）
未提交 TOTP 时逐个 GET 业务页：
```
/profile/ /deposit/ /ticket/ /chat/ /seller/ /staff/ /news/ /history/ /export/
```
判据：全部 `302 Location: /auth/`，而 `/auth/2fa/` 返回 `200`。
> 若业务页直接 200，说明门禁本身失效，是另一条更高危的漏洞，**不要按本条报**。

## 3. 失败尝试批量投放（核心）
同一 pending 会话，重复 POST，每次换一个错误 6 位码，间隔 0.3–0.5s，共 15 次：
```http
POST /auth/2fa/ HTTP/1.1
Host: <target>
Content-Type: application/x-www-form-urlencoded
Cookie: csrftoken=<csrf>; sessionid=<pending>

csrfmiddlewaretoken=<csrf>&totp=<100001..100015>
```
判据（全部满足才成立）：
- 每次 `200`，页面含错误节点（例：`<p id="otpError">Bad 2FA code</p>`），响应长度恒定；
- 无 `429` / `403` / 验证码 / 冷却 / 账号锁定文案；
- 延迟无逐次放大（无指数退避）。

## 4. 失败后正确码仍可用（证明失败不计数）
紧接着提交当前时间步的正确码：
```http
POST /auth/2fa/ ... &totp=<当前正确码>
```
判据：`302 Location: /news/`（或业务首页），登录完成。

## 5. 重放对照（区分「单次消费」与「失败计数」）
两个独立 pending 会话先后提交**同一当前码**：
- 第二个返回 `200` + `This 2FA code has already been used`。
> 说明实现里有"一码一用"，但失败尝试不计数。看到"有防重放"别误判成"有防爆破"。

## 6. 影响量化
6 位码、服务端接受 ±1 时间步 → 单次命中概率 ≈ 3/1e6 ≈ 3e-6。
无限速 → 期望约 3.3e5 次尝试；按 0.4s/次单线程约 37 小时，多并发/多出口可线性缩短。
口令阶段被 Turnstile/图形码挡住的成本，在 2FA 阶段被完全绕过（2FA 页无任何人机校验）。

## 7. 附带：关闭「登录需 2FA」不要求口令再认证
```http
POST /profile/ HTTP/1.1
Content-Type: application/x-www-form-urlencoded
Cookie: sessionid=<已通过2FA的会话>

csrfmiddlewaretoken=<csrf>&toggle_fa2_login_required=1&fa2_login_required=0&fa2_toggle_code=<当前TOTP>
```
- 空码 / `000000` → 被拒，`fa2_login_required` 保持 1（码确实在起作用）；
- 正确当前码 → `302`，随后 `GET /profile/` 显示 `fa2_login_required=0`，**全程未要求重新输入口令**。
- 含义：一个已登录会话 + 一枚 TOTP 即可单方面把账号安全策略降级（此为同一入口上的次要缺陷，实测后务必恢复原状）。

## 8. 常见失败原因（假阴性排查）
| 现象 | 原因 |
|---|---|
| 回登录页 / 403 | Turnstile token 不是在真实浏览器上下文签发 |
| 算术码后回登录页，sessionid 未进入 pending | 图形码答案算错或 captcha_nonce 过期 |
| `403 CSRF verification failed` | 未带 `csrfmiddlewaretoken`，或用了上一个页面的旧 token |
| 中途 `302 → /auth/` | 同账号在别处登录顶掉了 sessionid；或换了出口 IP |
| 正确码也被判错 | 本机时钟偏移 >30s，先 NTP 对时；服务端容差为 ±1 时间步 |
| 只有 429 无锁定文案 | 那是有限速；若 429 但可换 IP 继续，按限速绕过另记 |

## 9. 本次实测回显要点
- 15 连发错误码：全部 `200`、`LEN=9776`、`187–616ms`、`Bad 2FA code`，无 `429/403`。
- 第 16 发正确码：`302 Location=/news/`。
- 两个 pending 会话同码重放：第二个 `200` + `already been used`。
- `fa2_login_required` 从 1 → 0 无需口令；空码被拒。
