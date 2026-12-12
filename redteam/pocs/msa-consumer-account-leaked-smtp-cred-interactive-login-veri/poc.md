# 泄露 SMTP 口令 → Microsoft 消费者账号交互式登录实测

## 0. 适用场景
运营台 / SaaS 后台的配置字典里泄露了发信邮箱（`EMAIL_CONFIG` 之类的键），典型形态：
`{"host":"smtp.office365.com","username":"<mailbox>@outlook.com","password":"<明文口令>"}`。
不要只拿它去试 SMTP —— 微软已对 Outlook.com **全局关闭 IMAP/POP/SMTP 的 Basic 认证**，
535 / `NO Basic authentication is disabled` 只说明协议被禁，**不能证明口令错**。
正确做法是把它放到 Microsoft 消费者账号的登录链路上实测。

## 1. 前置条件
- 已拿到邮箱账号 + 明文口令（来源：匿名配置接口，例
  `GET https://<ops-host>/api/admin/common/getDictByTypes/EMAIL_CONFIG`，无 Cookie/Authorization）。
- 出网可达：`login.microsoftonline.com`、`login.live.com`、`account.live.com`、`outlook.live.com`。
- 一个能执行 JS 的浏览器（Playwright/Puppeteer；xvfb 下有头模式成功率最高，见 §3 坑位）。
- 同一账号的尝试次数有限，**先判存在再验口令**，别直接拿字典怼。

## 2. 第一步：判账号存在 + 是否配置了口令（无锁定风险）
```bash
curl -sS --noproxy '*' -X POST \
  'https://login.microsoftonline.com/common/GetCredentialType?mkt=en-US' \
  -H 'Content-Type: application/json' \
  -H 'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36' \
  -d '{"Username":"<mailbox>@outlook.com","isOtherIdpSupported":true,"checkPhones":false,"isRemoteNGCSupported":true,"isCookieBannerShown":false,"isFidoSupported":true,"country":"US"}'
```
判据：
| 字段 | 含义 |
|---|---|
| `IfExistsResult: 5`（配合 `DomainType: 2`） | **账号存在**（0/5 语义随场景变，本项目实测 5 = 存在；1 = 不存在） |
| `Credentials.HasPassword: true` | 该账号配置了口令凭据（不是纯无密码/纯 IdP） |
| `Credentials.PrefCredential: 6` | 首选口令登录 |
| `IfExistsResult: 1` | 账号不存在 → 直接放弃，别浪费口令尝试 |

这一步不消耗口令尝试配额，可安全用于批量筛选。

## 3. 第二步：交互式登录判口令真伪（唯一可信判据）
Basic 认证全关之后，**只有浏览器登录链路的成功响应算数**。

流程（Playwright，Chromium，推荐 `headless=False` + xvfb）：
1. `GET https://login.live.com/`
2. 填 `input[type=email]` = `<mailbox>@outlook.com` → 点 **Next**
3. 若出现 `Verify your email — We'll send a code to d***@gmail.com`
   → 说明该账号有恢复邮箱（**信息泄露：泄露了第三方邮箱前缀/域名**），点 **Use your password** 切到口令框
4. 填 `input[type=password]` = `<泄露口令>` → 点 **Next**

成功判据（按出现顺序逐条比对，缺一不可）：
- `checkpassword.srf` → HTTP **200**
- `ppsecure/post.srf` → HTTP **200**，紧随 **302**
- 落地 URL 含 `https://account.live.com/tou/accrue` （条款 interstitial = 已通过认证）
- 页面 DOM 里出现该账号邮箱
- `Set-Cookie` 中出现 **`__Host-MSAAUTH`**（另见 `MSPVis`、`IPT`、`amsc`）
→ 到此口令已被微软接受，**判定为真实有效口令**，与"服务协议"或"邮箱能否打开"无关。

保存 `storage_state`（含 `__Host-MSAAUTH`）供后续复用：
```python
ctx.storage_state(path="state.json")
```

## 4. 第三步：判断凭据当前"可收割面"
落地页决定下一步，别把三者混为一谈：

| 落地 | 含义 | 处置 |
|---|---|---|
| `account.live.com/tou/accrue` → 点 Next 后进 `outlook.live.com/mail` | 完全可用 | 读运营邮件、重置链接、第三方通知 |
| `account.live.com/Abuse?uiflavor=web&id=...&lmif=40&abr=1`，正文 `Your account has been locked … show you're human` | **账号存在 + 口令正确，但被微软以违反服务协议滥用锁定** | 不是口令问题。需真人验证 / 干净住宅 IP 解锁；或换 App Password 之外的其他凭据（设备码、refresh token 历史泄漏） |
| 302 到 `www.microsoft.com/microsoft-365/outlook/...`（营销页） | 未进入 OWA | 多半同上（锁定/风控），或 Cookie 未被接受 |

`GET https://outlook.live.com/mail/0/` 带 `__Host-MSAAUTH`：
- 200 且出现邮件列表 → 读信成功；
- 302 到 `www.microsoft.com/.../outlook` → 未进 OWA，**本轮 Mailbox 不可读**。

## 5. 失败判据表（避免把策略阻断误判为口令错误）
```text
imap-mail.outlook.com:993   a1 LOGIN "<mailbox>" "<pwd>"
  → a1 NO Basic authentication is disabled.        # 微软全局关闭 Basic，与口令无关
smtp.office365.com:587      AUTH LOGIN ...
  → 535 5.7.3 Authentication unsuccessful [SI2PR01CA0035...]   # 同上，legacy AUTH 被禁
```
含义：Outlook.com 个人账号已不再支持 Basic/IMAP/SMTP 明文认证，SMTP 发信也必须走
OAuth2 / App Password（且 App Password 需账号未被锁 + 已开两步验证）。
**这两条报错不能作为"口令无效"的结论。**

## 6. 常见失败原因
1. 只在 IMAP/SMTP 上试 → 全部 535，误判"口令是假的"。→ 必须走浏览器链路。
2. 直接无头 headless 模式 → 微软风控判定为自动化，出机器人验证。→ `xvfb-run` + 有头 Chromium、真实 UA、住宅出口 IP。
3. 同一账号短时间多次失败 → 触发锁定/风控，后续再试全是 Abuse 页。→ 一个账号 ≤3 次，失败即停，冷却 24h。
4. 恢复邮箱提示被当成"账号异常" → 它其实是**账号归属信息泄露**（`d***@gmail.com` 前缀+域名），可作为社工/找回链路的输入。
5. 拿到 `__Host-MSAAUTH` 就以为能读信 → 锁定态下该 Cookie 仍被重定向到营销页；必须看 `/mail/0/` 是否 200。

## 7. 影响面（写报告用）
- 泄露的运营发信邮箱口令 = 平台对外的"可信身份"：可接收密码重置、第三方通知、发票/对账邮件。
- 若该口令与平台自身账号复用（资金盘极常见），可直接横向到后台/邮箱/云服务。
- 账号绑定恢复邮箱还额外泄露了运营个人邮箱域名与前缀。

## 8. 纪律
- 只做认证成立性验证；不发送、不删除、不改密、不导出通讯录。
- 不把口令/Refresh Token 原文写入报告或知识库，一律 `<REDACTED>`。
- 锁定态即停手，不要反复尝试去"解封"（会加重风控并留下日志）。