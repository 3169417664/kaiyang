# Cloudflare Access 邮箱 OTP 三环节无频控 / 无锁定

## 适用前提
- 目标应用由 Cloudflare Access（Zero Trust）保护，使用邮箱 One-Time PIN 登录（登录页只有一个 `input[type=email]`、无任何 IdP 按钮时，单因子邮箱 OTP 即该后台唯一入口）。
- 零凭据；任意一台能访问 `<team>.cloudflareaccess.com` 的主机（Cloudflare 边缘，无需任何账号）。
- 先访问受保护路径拿 302 Location 里的 `kid` 与 `meta`（`meta` 有效期实测 300s，可随时重取，不构成限速）。
- **多租户已验证**：该行为属 `<team>.cloudflareaccess.com` 边缘产品自身，与具体业务无关，已在两个互相独立的租户、两个不同应用上复现。换租户可照搬思路，但每次仍须现取 kid/meta 并实测确认，勿直接外推。

## 端点与复现

### 0) 取新鲜 kid / meta
```http
GET https://<app>/<any-protected-path> HTTP/1.1
Host: <app>
User-Agent: Mozilla/5.0 ...
```
→ 302，`Location: https://<team>.cloudflareaccess.com/cdn-cgi/access/login/<app>?kid=<kid>&meta=<JWT>&redirect_url=%2F`
（`meta` JWT 解码可看 `service_token_status` / `auth_status` / `mtls_auth.cert_presented`，用于判断是否存在服务令牌或 mTLS 旁路；实测租户中三者分别为 false / NONE / false。）

### 0.1) 零成本前置指纹：受保护资源元数据
```http
GET https://<app>/.well-known/cloudflare-access-protected-resource/ HTTP/1.1
```
→ 200
```json
{"resource":"https://<app>","protected":true,"team_domain":"<team>.cloudflareaccess.com",
 "authorization_servers":["https://<team>.cloudflareaccess.com"],
 "authentication_methods":[{"name":"cloudflared"}, ...]}
```
一次请求即可确认「是否 CF Access 保护 + team 域名 + 支持的认证方式」，比解析 302 Location 更直接。
判读注意：`authentication_methods` 未列邮箱 OTP **不代表**没有——Access 内置 One-Time PIN 不体现在该列表里，需以登录页实际可见字段为准。
> 小坑：该路径字面含 `rce`（resou**rce**），部分日志/入库管线会把它替换成 `command execution validation`，于是路径看起来像 `...-resoucommand execution validation`。那是脏数据，真实路径是 `...-protected-resource`。

### 1) 发码：任意合法格式邮箱一律受理
```http
POST https://<team>.cloudflareaccess.com/cdn-cgi/access/verify-code/<app>?kid=<kid>&meta=<meta>
Content-Type: application/x-www-form-urlencoded
Origin: https://<team>.cloudflareaccess.com
Referer: <上一步 login 页 URL>

email=<任意合法格式邮箱>
```
→ 302，`content-length: 0`，Location 尾部追加 `&nonce=<42字符>`。

判据：无白名单 oracle、无 Turnstile、无人工校验，任何邮箱都能驱动发码动作。挑战页 200，可见文本 `A code has been emailed to <提交地址>. / It expires in 10 minutes.`，地址逐字回显（**回显只证明受理，不证明真实投递**）。

实测被受理的四类地址（同一实例全部 302 + 42 字符 nonce）：
- 合成 / 不可投递域：`cfaccessprobe.<rand>@example.com`
- **目标自有域**：`ops-probe-<rand>@<目标主域>` ← 关键：不存在「只允许公司域/员工域」的白名单
- 一次性邮箱域：`<rand>@tanpony.com`（temp-mail.io）、`<rand>@inboxkitten.com`

### 2) 校验：同一 nonce 连错不计数、不锁定、不作废
```http
POST https://<team>.cloudflareaccess.com/cdn-cgi/access/callback
Content-Type: application/x-www-form-urlencoded
Origin: https://<team>.cloudflareaccess.com

code=<6位数字>&nonce=<42字符原样>
```
四态可分（用来确认打到了哪一层，也是最好的自证判据）：
- 错码 → `302 / len=0`，`Location ...&state=unauthorized`，`Set-Cookie: CF_Session=<11字符>`
- 非 6 位数字（如 `AAAAAA`）→ `404 / 34992B`
- nonce 被改（任一字符）→ `400 / 34938B`
- **nonce 过期（TTL 到期后）→ `410 / 35508B`**

同一 nonce 连续提交 4 个不同错码（111112 / 111113 / 111114 / 111115）后：四次全 `302 / len=0 / state=unauthorized`，无 429、无 `Retry-After`、无 `x-ratelimit-*`、无延迟递增，nonce 未被作废 → 在线口令尝试面。

### 3) 重发：无频控
```http
GET https://<team>.cloudflareaccess.com/cdn-cgi/access/resend-code?nonce=<42字符>
```
连发 5 次（间隔 5s）全部 `200 / len=0`；另一实例间隔 10s 连发 2 次同样 `200 / len=0`。无 429、无 Retry-After、无锁定提示。可对同一邮箱反复触发一次性验证码邮件 → 验证码轰炸面。

## 判据总结
- 三环节（发码 / 校验 / 重发）均无频率限制与失败计数。
- 发码侧零门槛，任意邮箱（含合成域与目标自有域）可被驱动。
- 校验侧同 nonce 可在线尝试，不因失败作废。
- 负控：错码后下发的 `CF_Session` 再打受保护 API（`/api/admin/*`、`/api/manage/*` 等）仍 302 到 Access 登录；`GET /cdn-cgi/access/get-identity` → 400 `{"err":"no app token set"}`。不构成任何授权。

## 投递侧观察（重要，别误判为「端点不可用」）
- 两个实例累计 5+ 个自控邮箱在 150~250s 观察窗口内 **0 封到达**；对照信箱（此前确实收到过该平台邮件的地址）仍保留旧信，证明信箱与 token 有效 → 这是投递层过滤/静默丢弃，而不是发码未被受理。
- 高发于一次性/临时邮箱域（maildrop.cc、guerrillamailblock.com、mail.tm 的 fldubai.com、tanpony.com、inboxkitten.com 等）。
- 结论：**判「受理」只看 302 + nonce，不看收信**；判「能登录」必须拿到真码并换出 `CF_Authorization`。取信优先用能正常接收该租户邮件的自有域信箱。

## 定级与边界（重要）
- 6 位纯数字 = 1e6 空间；nonce TTL 600s；实测单发 0.2~0.7s ⇒ 单窗口理论尝试量级约 1e3，**不足以穷举**。
- 因此按 `low` 记录为「可滥用的验证码投递与在线尝试面」，**不是账户接管**。未取得 `CF_Authorization` 时不得上调定级。
- 不要做穷举或频率压测；不要向非自控邮箱提交验证码（会真实发信，构成骚扰）。

## 常见失败原因
- 用了超过 300s 的旧 `meta`：页面报错或 nonce 取不到，需重新 GET 受保护路径（每次请求现取最稳）。
- 把 `verify-code` 当成校验端点：那是**发码**端点，真正校验是挑战页 form action `/cdn-cgi/access/callback`。
- nonce 未原样回传：结构为 30 字符随机 + 12 字符 base64(unix 时间戳)，改任一字符即 400。
- 用错 UA / 缺 Origin / 缺 Referer：个别租户校验较严，可能被拒或落到不同分支；照抄桌面 Chrome UA + Origin + Referer 最稳。
- 租户已启用边缘频控：出现 429 / `Retry-After` 即本结论对该租户不成立，应如实记录为阴性。
- 代理污染：必须 `--noproxy '*'`（或显式直连），部分平台 mitm 代理会把 CF 边缘响应改写/拦成 000。