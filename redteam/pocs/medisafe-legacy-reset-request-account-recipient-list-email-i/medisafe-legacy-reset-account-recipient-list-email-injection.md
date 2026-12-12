# Medisafe legacy 密码重置 account 参数收件人列表注入（匿名品牌邮件群发）

## 一、结论

`GET https://sync.medisafeproject.com/api/1.0/user/password/reset/request?account=<值>` 的 `account`
被原样交给 Amazon SES 作为**收件人列表**：

- 逗号分隔的多个地址会被 SES 拆开并**逐一投递**；
- 发件人固定 `"Medisafe Inc." <info@medisafe.com>`，经 Amazon SES 发送，DKIM `d=medisafe.com` 有效；
- 正文为固定 HTML 模板，并把 `account` 原始值**原样回显**在正文中。

任意未认证者均可借此以官方品牌与发信信誉，向任意数量的有效邮箱批量投递邮件。
但由于服务端是按**整串 account** 查库，含已注册账号的逗号列表不会命中任何账号，
只会下发「未注册」模板，**不含 `resetpassword?id`**，因此**不构成账号接管**。

> 等级：medium（品牌邮件群发 / 垃圾邮件与钓鱼前置），不是 ATO。

## 二、前置条件

1. HTTPS 可达 `sync.medisafeproject.com`（生产；staging 为 `stgsync.medisafeproject.com`，同路径不同库）。
2. 两个以上**可读的自控邮箱**，例如 mailinator 公共收件箱
   （`GET https://www.mailinator.com/api/v2/domains/public/inboxes/<localpart>` 与 `/messages/<msgid>`）。
3. 不需要任何登录态、authtoken、g-recaptcha-response、CSRF。
4. 本机存在 TUN / fake-IP / 全局代理时：curl 加 `--noproxy '*'`，Python `requests` 用 `trust_env=False`。

## 三、复现步骤

> 占位符：`A@example.com` / `B@example.com` 为自控可读邮箱。

### 0) 基线：单地址（确认链路正常）

```
GET /api/1.0/user/password/reset/request?account=A@example.com HTTP/1.1
Host: sync.medisafeproject.com
```

```
HTTP/1.1 200 OK
Content-Length: 16

{"resultCode":1}
```

A 箱收到 `info@medisafe.com` 的 "You requested a new Medisafe password"，
正文链接形如 `https://medisafe.com/resetpassword?id=<UUID>`。

### 1) 核心：逗号拼接收件人列表

```
GET /api/1.0/user/password/reset/request?account=A@example.com,B@example.com HTTP/1.1
Host: sync.medisafeproject.com
```

```
HTTP/1.1 200 OK
Content-Length: 16

{"resultCode":1}
```

- 实测耗时 **3.69s**（单地址约 0.98s），与「发生两次 SES 投递」一致。
- A 箱与 B 箱**各自收到独立副本**（不同 msgid），
  `Received: ... with SMTP for B@example.com` 说明 SMTP 层确实向每个收件人投递。
- `To: "A@example.com, B@example.com"`。
- 正文回显：`... reset your Medisafe password for the account: A@example.com,B@example.com ...`

### 2) 读信验证（mailinator 公共 API）

```
GET /api/v2/domains/public/inboxes/<A_localpart> HTTP/1.1
Host: www.mailinator.com
```
```
GET /api/v2/domains/public/inboxes/<A_localpart>/messages/<msgid> HTTP/1.1
Host: www.mailinator.com
```

两箱分别取到同一模板：
**"Unfortunately there is no account registered with this email address."**，
**没有 `resetpassword?id` 链接**。

## 四、判据

三条齐了才算「收件人列表注入」成立：

1. 多地址请求返回 `200` + `{"resultCode":1}`，且耗时约为单地址的倍数；
2. A、B 两箱**各自**出现独立副本（不是一封共享信）；
3. `To` 头含全部地址，正文回显整串 `account`（未转义）。

## 五、影响上限（重要，别夸大成 ATO）

**可做到**
- 匿名以 `info@medisafe.com`（Amazon SES、DKIM 有效）向任意有效地址列表批量投递固定模板邮件；
- 用于品牌滥用、垃圾邮件、钓鱼前置（邮件本身可信，后续钓鱼可借势）、发信信誉与配额消耗。

**做不到**
- 拿不到 `resetpassword?id`：逗号串整体查库不命中账号，只回「未注册」模板；
- 不能自定义正文 / 链接 / HTML；
- 不能读取任何用户字段，端点无鉴权态、无代码执行、无文件写入。

> 单地址且恰好是已注册账号时，确实会收到带 `resetpassword?id` 的重置邮件——
> 那属于「零校验重置链」，见 kb 830（staging 端到端改密接管）与 kb 964（生产 + 公开收件箱域接管）。
> 本条只记录**账号参数被当作收件人列表**这一点，两条链路不要混写。

## 六、阴性对照（已实测，别重复浪费请求）

| 变体 | 结果 |
|---|---|
| `%0d%0aBcc:B` | 200 `{"resultCode":0}`，零投递 |
| `%0aCc:B` | 200 `{"resultCode":0}`，零投递 |
| `%0d%0aTo:B` | 200 `{"resultCode":0}`，零投递 |
| `%0d%0aSubject:HX55260` | 200 `{"resultCode":0}`，零投递 |
| `%0d%0aReply-To:B` | 200 `{"resultCode":0}`，零投递 |
| `%0d%0aContent-Type:text/html` | 200 `{"resultCode":0}`，零投递 |
| `%00` 截断 | `{"resultCode":0}`，零投递 |
| `"%22A%22"` 带引号 | `{"resultCode":1}`，但无邮件产生 |
| `"<b>x</b>" <A>` / `"<a href=...>Reset</a>" <A>` / `"<img src=...>" <A>` | `{"resultCode":0}`，零投递（发信前即被拦） |

结论：**只存在收件人列表注入 + 纯文本回显**；头注入（CRLF）与 HTML 正文注入均不通。

## 七、证伪条件

- 若逗号拼接时**只有第一个地址**收到信（或只投给第一个地址），则「收件人列表」不成立；
- 若多地址请求返回非 200 或 `resultCode≠1`，则不成立；
- 若任一投递副本中出现 `resetpassword?id` 或未转义的可控 HTML，则「不构成接管 / 无 HTML 注入」的判定错误。

本轮两箱各自收到独立副本、均无 reset 链接，判定成立。

## 八、失败常见原因

| 现象 | 原因 / 处置 |
|---|---|
| 只有第一个地址收信 | 列表未被拆分，注入不成立 |
| `resultCode` 0 且零投递 | 入参含引号/控制符/HTML 被拦，换纯逗号分隔 |
| 收不到信 | 收件方反垃圾、邮件延迟 10~30s、或 mailinator 限速 |
| mailinator 返回 500 / Cloudflare 1015 | 时间窗限速，间隔数秒重试 |
| 经公共中转（r.jina.ai / allorigins / corsproxy）访问失败 | 被挡，改直连 |

## 九、修复建议

1. `account` 只接受**单个合法邮箱**，按 RFC5322 单地址严格校验，拒绝逗号、空格、尖括号、display-name。
2. 绝不把用户入参直接作为 SES 收件人列表；多收件人需求应走服务端独立字段 + 白名单。
3. 重置请求接口增加验证码与速率限制；邮件模板对所有回显字段做 HTML 转义。
4. `resultCode` 统一化，避免行为差异被用于探测。

## 十、节奏与红线

- 全程使用自控邮箱，每发间隔 ≥2~3s，零并发，避免对真实用户造成轰炸。
- 该端点对不存在的邮箱也返回 `resultCode 1`，**不能**用来判断账号是否存在（存在性用 v3 `credentials/email` 的 409/200 oracle，见 kb 963）。