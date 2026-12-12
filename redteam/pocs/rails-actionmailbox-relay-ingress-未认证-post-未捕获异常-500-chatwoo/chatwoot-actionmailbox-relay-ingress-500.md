# Rails ActionMailbox relay ingress：未认证 POST → 未捕获异常 500（错误面判定）

## 背景与适用面

- 目标：Rails 7.x + ActionMailbox 的站点（本例 Chatwoot 4.18.0 / Rails 7.2）。
- 入口：`/rails/action_mailbox/<ingress>/inbound_emails`，`<ingress>` ∈ relay / mandrill / mailgun / postmark / sendgrid。
- 想回答两个问题：
  1. 这个部署到底挂了哪些 ingress、relay 是否对外开放；
  2. 未认证 500 是不是可以升级成邮件注入（本例答案：**否**）。

## 复现步骤（4 组对照，单出口、间隔 1-2s）

```bash
B=https://support.example.com   # 换成目标站点根，无尾斜杠

# 1) 无 Authorization、无 body
curl -sS -o /dev/null -D - -X POST "$B/rails/action_mailbox/relay/inbound_emails" \
  -w '\n[code=%{http_code} size=%{size_download}]\n'

# 2) 带 Basic + message/rfc822 任意邮件
curl -sS -o /dev/null -D - -X POST "$B/rails/action_mailbox/relay/inbound_emails" \
  -u actionmailbox:test -H 'Content-Type: message/rfc822' \
  --data-binary $'From: a@b.c\nTo: x@example.com\nSubject: t\n\nx' \
  -w '\n[code=%{http_code} size=%{size_download}]\n'

# 3) 对照：同路径 GET
curl -sS -o /dev/null -D - "$B/rails/action_mailbox/relay/inbound_emails" \
  -w '\n[code=%{http_code} size=%{size_download}]\n'

# 4) 对照：其它 ingress（mandrill）
curl -sS -o /dev/null -D - -X POST "$B/rails/action_mailbox/mandrill/inbound_emails" \
  -H 'Content-Type: application/x-www-form-urlencoded' --data 'mandrill_events=%5B%5D' \
  -w '\n[code=%{http_code} size=%{size_download}]\n'
```

## 本环境实测回显（Chatwoot 4.18.0 / Rails 7.2，2026-11-04，3/3 复现）

| # | 请求 | 结果 |
|---|------|------|
| 1 | POST relay，无凭据无 body | `HTTP/2 500`，`content-type: text/html`，`content-length: 3403`，`x-runtime: 0.029407`，带 `x-request-id` |
| 2 | POST relay，`-u actionmailbox:test` + message/rfc822 | `HTTP/2 500`，`content-length: 3403`，`x-runtime: 0.009151` |
| 3 | GET relay | `HTTP/2 404`，`content-length: 3378`（应用 404 页） |
| 4 | POST mandrill ingress | `HTTP/2 404`，`content-length: 0` |

结论要点：
- 500 只在 **POST relay** 上出现；GET 同路径是 404 ⇒ 不是全局兜底页，是路由专属行为。
- 带/不带 Basic、带/不带 body 都是 500 ⇒ 与该端点期望的凭据格式无关，路由本身即触发。
- 其它 ingress 一律 404/0 ⇒ 该部署**只配置了 relay**。
- 500 响应体是通用「Something went wrong」类应用错误页：不含异常栈、类名、行号、密钥；
  未观察到 204、也未观察到邮件落库。
- 因此定性：**未认证可触发的错误面 / 日志放大点（low）**，
  **不是** ActionMailbox 邮件注入，也不能据此伪造入站邮件。

## 判据速查

- 确认错误面：`POST relay → 500 应用错误页` 且 `GET relay → 404` 且 `POST 其它 ingress → 404 + content-length: 0`。
- 判定为正常（无此面）：`POST relay → 401` 且带 `WWW-Authenticate: Basic realm=...`。
- 判定为未挂载：`POST relay → 404`（ActionMailbox 路由不存在或 ingress 不是 relay）。
- 判定被前置拦截：403 / 502 / 503，响应头出现 Cloudflare / WAF 特征 —— 需直连源站或 `--resolve` 重测。

## 失败时的常见原因

1. 死认 `content-length: 3403`：不同 Rails/Chatwoot 版本错误页大小不同，必须用上面这组**对照关系**判定，而不是固定字节数。
2. GET 也返回 500：说明是全局异常兜底页，不能说明路由存在。
3. 换 ingress 仍 500：可能多个 ingress 都被配置，或 500 来自前置层；此时补一次随机路径 POST 做基线对照。
4. 把 500 当注入成功：没有任何 204、没有邮件落库、没有异常细节回显时**不要**升级结论。

## 武器化评估

- 只能用于：识别 ActionMailbox 部署与唯一 ingress、确认匿名可触发的应用错误路径（错误监控噪声/日志放大/极轻度可用性面）。
- 不能用于：伪造入站邮件、绕过 ActionMailbox 的 ingress 鉴权、读配置或横向。
- 严重度按 low 记，别在报告里写成邮件注入或未授权操作。
