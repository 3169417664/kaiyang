# QRISOKE 收单方运营后台 agent.qrisoke.id 登录面

## 结论（为何只记 low）
- 登录面为 **Next.js Server Action**：`POST /login` + `Next-Action: <id>` + <REDACTED>（`$ACTION_KEY`、`username`、`password`），服务端可直接被外部驱动。
- 登录页 **无图形验证码**；表单只有 `username` / `password` 两字段。
- 页面 **无 `/register`、`/forgot`、`/reset`** 入口（17 个 `_next` chunk 内也未见），即无自助注册/找回，运营面唯一入口 = 该登录 + 2FA。
- 口令通过后仍需 **6 位 Authenticator OTP**（chunk 里 login 成功返回 `{success,qr,token}` 并弹 2FA Dialog，字段 `pin_1..pin_6`），所以即便口令枚举成功也要过 OTP。
- **限速强度未确证**：同一探测请求多次复现出现 Cloudflare TLS 层间歇重置（curl(35) unexpected eof / 000，约 1/3 失败），但这是 TLS/边缘层现象，不是应用层 429/锁定回显；无法据此断定应用层无频控。属于「暴露面 + 待验证风险」。

## 前置条件
- 目标可达（HTTPS，Cloudflare 前置）；无需任何凭据即可读登录页与 action id/key。
- 需要有效商户/代理账号才能验证口令枚举是否真的可行（本轮不具备）。

## 复现步骤
1. **取登录页 + action 元数据**
   ```
   curl -s -i -A "$UA" https://agent.qrisoke.id/login -o login.html
   grep -oE '\$ACTION_[0-9]+:0=[^>]*|\$ACTION_KEY=[0-9a-f]+' login.html
   ```
   期望：200，title=`Login - QRISOKE`，hidden 中有 `$ACTION_1:0={"id":"<actionId>","bound":"$@1"}` 与 `$ACTION_KEY=<hex>`。
2. **确认无注册/找回入口**
   ```
   for p in register forgot reset signup; do
     curl -s -o /dev/null -w "$p %{http_code}\n" -A "$UA" https://agent.qrisoke.id/$p; done
   ```
   期望：均为 404（或落到登录页），无独立注册/找回路由。
3. **驱动登录动作（探测）**
   ```
   curl -s -i --http2 -A "$UA" \
     -H "Origin: https://agent.qrisoke.id" \
     -H "Next-Action: <actionId>" \
     -F '$ACTION_KEY=<key>' -F 'username=<u>' -F 'password=<p>' \
     https://agent.qrisoke.id/login
   ```
4. **静态确认 2FA 前置**：下载页面引用的 chunk，grep `pin_1`/`qr`/`success`，确认登录成功后进入 OTP 而非直接进后台。

## 判据
- `500 text/x-component {"digest":"..."}` = 动作被执行、凭据错误（说明 Server Action 可外部直接驱动，登录动作未绑定浏览器会话）。
- `200` 且体内含 `{success, qr, token}` = 口令正确（下一步是 2FA OTP）。
- 页面无验证码字段、无 register/forgot 路由 = 无注册入口、口令阶段无图形验证码。

## 失败 / 常见原因
- **curl(35) TLS unexpected eof / 000**：Cloudflare 对该出口间歇重置。降速、换出口 IP/UA 重试；不要把它误判成应用层封禁。
- **Next-Action 报 digest 变动**：action id 每页可能变化，务必用本页 GET 到的 id，不要复用旧值。
- **$ACTION_KEY 缺失/过期**：key 随页面下发，POST 必须带上与页面配对的 key。
- **误判「无频控」**：本轮仅少数请求，且全程 CF 干扰，不能据 TLS 重置推断应用层无限速——需有效账号 + 稳定出口做定量测试才能坐实。