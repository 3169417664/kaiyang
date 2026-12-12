（本条为原条目的量化补全，共两轮实测：2026-11-18 首轮 15 连发 + 本轮 500 连发/并行/TTL）

## 0. 前置
- 已知目标账号口令；能过密码阶段算术图形码 + Cloudflare Turnstile（浏览器上下文签发，一次一 token）。
- 目标账号已启用 TOTP 2FA；只在自控测试账号上做。
- 固定出口 IP。csrf 可直接用 csrftoken cookie 值作 csrfmiddlewaretoken（Django 接受 32 位 secret）。

## 1. 拿 pending 会话
POST /auth/（login/password/captcha/captcha_nonce/cf-turnstile-response/csrfmiddlewaretoken）→ 200 落地 /auth/2fa/，Set-Cookie 新 sessionid（pending）。
门禁基线：未过 TOTP 时 /profile/ 等业务页 302→/auth/，/auth/2fa/ 200（门禁本身有效，别误报为 2FA 可绕过）。

## 2. 单会话批量错码（核心）
POST /auth/2fa/ body=csrfmiddlewaretoken=<cookie csrftoken>&totp=<6位错码>，串行连投。
本轮 500 次（000001..000500）：500/500 = 200、长度恒 9776B、"Bad 2FA code"、无 429/403/锁定/退避；每 50 次探 /auth/2fa/ 仍 200 → 错码不消耗会话。

## 3. 并行度
多个独立 pending 会话可同时存在（新登录不踢旧 pending），各会话错误计数互不感知。
实测两轮：各 4.3–4.4 rps，2 会话合计 8.5–8.8 rps，p50≈220ms 无膨胀，0 异常。同一账号累计 600 次失败仍无锁定。

## 4. 失败后正确码仍可用
500 次错码后提交当前正确码 → 302 Location=/news/，sessionid 轮换，新会话 /profile/ 200。

## 5. 硬限制：pending TTL≈180 秒
pending 2FA 会话从密码登录起算约 180s 到期（10s 一次探活不续期；实测 D 183s、E 179–189s），到期后 /auth/2fa/ 也 302→/auth/。每会话可用预算 ≈4.3rps×180s≈774 次猜测；超出需重新过密码阶段（Turnstile+图形码）。

## 6. 量化
±1 时间步 → 3e-6/次；期望 333,333 次、中位 231,049、95% 998,571。
≈431 个 pending 会话可达期望；N 并行吞吐 ≈N×4.3rps（10 会话≈43rps≈2.2h，20 会话≈1.1h），代价是每 180s/会话重登。
瓶颈已转移到密码阶段的人机校验：若另有 Turnstile 服务端求解（同 sitekey）与算术码 solver，则可全自动。

## 7. 附带：关闭「登录需 2FA」不要求口令再认证（首轮实测）
POST /profile/ fa2_login_required=0&fa2_toggle_code=<当前TOTP> → 302，状态变 0；空码/000000 被拒。

## 8. 假阴性排查
回登录页/403=Ticket token 非浏览器上下文；Bad captcha=算错；403 CSRF=旧 token；中途 302→/auth/=TTL 到期或换 IP；正确码也被判错=本机时钟偏移>30s。

## 9. 首轮实测回显
15 连发：全 200/LEN=9776/187–616ms；第 16 发正确码 302→/news/；两 pending 会话同码重放第二个 200 "This 2FA code has already been used"（有一码一用，但失败不计数）。