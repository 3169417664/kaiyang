# Bitunix 用户中心公共发码接口未授权向任意未注册邮箱投递品牌验证码邮件

## 结论

`POST https://api.bitunix.com/web/api/public/v1/user-center/security/validate/send`
是**完全匿名**的公共接口：

- 不需要 Token / Cookie / 登录态；
- 不校验 `account` 邮箱是否已在 Bitunix 注册；
- 受理即由后端签发 6 位码并经自有通知域真实投递；
- 42 秒内同邮箱连发 2 次均成功、两枚码不同，无可观测冷却/频率限制/图形验证码。

危害定级 low：匿名批量触发品牌 OTP 邮件（邮件轰炸、钓鱼与社工掩护），
并可作为「向任意（含未注册）邮箱投递真码」的前置能力；**本条不主张账号接管**，
码是否被后续流程接受由 pre-check 的 50054 锁判定（另行跟踪）。

## 前置条件

1. `api.bitunix.com:443` 可达；零账号、零 Token、零 Cookie。
2. 一个可控可读收件邮箱。实测用 mail.tm：
   - `POST https://api.mail.tm/domains/{domain}/accounts` 建箱（或 `POST /accounts`）；
   - `POST https://api.mail.tm/token` 用 address/password 换 Bearer；
   - `GET https://api.mail.tm/messages` 列信，`GET /messages/{id}` 读正文。
3. 客户端注意：本机有 TUN / fake-IP / 全局代理时，`requests` 设
   `trust_env=False`、`verify=False`；curl 加 `--noproxy '*'`。
   否则可能拿到代理拦截页，出现「200 就以为命中」的假阳性。
4. 逐发间隔 ≥3.5s；只对自控邮箱测试。

## 第 1 步：匿名请求（原始请求原文）

```http
POST /web/api/public/v1/user-center/security/validate/send HTTP/1.1
Host: api.bitunix.com
Origin: https://www.bitunix.com
Referer: https://www.bitunix.com/account/security
Content-Type: application/json
BOX-ID: BQw89yySc+DxQ3iUcYEFQDZYZFsgOa8ZBjXQjMMYMuJ6lzsvzlo6isa9O/ufa6EiPPq87d9n4OGv7SpbP+M5pc==

{"account":"atx61725mi16g221@fldubai.com","email":"atx61725mi16g221@fldubai.com","isEmail":1,"type":2}
```

实测回包（HTTP 200 / 55B / sha16=a6ecd673495ca5fb）：

```json
{"code":"0","msg":"Success","data":null,"success":true}
```

B1、B3 两发逐字节同形。

## 第 2 步：确认真码确实投递（判据）

读收件箱（mail.tm，`GET https://api.mail.tm/messages`，`Authorization: Bearer <该箱 token>`）：

```
id=6af171892474c1388c015628
createdAt=2026-11-09T07:08:55+00:00
from=notifications@notify.bitunix.com
subject=[Bitunix] Security Verification Available
正文: Your verification code is: 530315
      This code is valid for 10 minutes.
```

三条件同时满足才判定成立：

1. 发件人是 `notifications@notify.bitunix.com`；
2. 主题含 `[Bitunix]` 且为验证码类邮件；
3. `createdAt` **晚于本次请求时间**（排除历史信/他人信）。

该邮箱为本轮 15:08 现场新建、此前从未在 Bitunix 注册 ⇒
同时证明「服务端不校验目标邮箱是否已注册」。

## 第 3 步：确认无频率限制 / 每请求现场签发

42 秒后用**完全相同的 body** 再发一次（同 endpoint、同头）：

```
HTTP 200 / 55B / {"code":"0","msg":"Success","data":null,"success":true}
第二封: id=6af171b3abe30489b5e91da0
        createdAt=2026-11-09T07:09:37Z
        code=447619   （与首封 530315 不同）
```

⇒ 每请求现场签发新码；同一收件箱 42 秒内连收 2 封，该窗口无可观测冷却。

## 辅助判据

- **account 必填**：去掉 account → `HTTP 200 / 64B sha16=41b42dc4e0915866 {"code":"2","msg":"Parameter error"}`。
- **BOX-ID 是否强制**：本轮沿用历史落盘值，未单测。换随机值先试，
  若仍回 code0 则该头非必需。
- **阴性对照（不是发码面）**：`/auth-web/api/public/verification/code/send`
  以 `identify`（32hex）或 private pre-apply 的 `applyCode=9973babbcd55d1945d2f1def967463c6`
  作 `verificationId`，均回 `HTTP 200 / 90B code=10147` 且无邮件到达。
  不要把两者混淆。

## 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 403 / 2710B「Access restricted」 | 命中边缘 WAF。换出口或改用能落到源站应用层的出口/UA |
| 200 但 body 不是 55B code0 | body 字段名或类型错：`isEmail` 必须是数字 `1`，`type=2`，`account` 必填 |
| code0 但收不到邮件 | 收件域被拒投（优先 mail.tm / mailsac 公共域）；或读箱 token 与建箱 token 不是同一账号 |
| 收到的是旧邮件 | 必须比对 `createdAt` 晚于本次请求时间 |

## 证伪条件

同一匿名请求换出口 / 换 UA 后不再回 code0；或目标邮箱收不到邮件；
或收到的邮件时间戳早于请求 —— 任一成立则「匿名向任意未注册邮箱发码」不成立。
实测两次均 code0，且两封邮件时间戳分别 07:08:55Z / 07:09:37Z，均晚于各自请求。

## 复现产物（原任务）

`D:\Atrex\ARTEX\ARTEX\app\data\tasks\1\i-sendchan3\{s3_chanB.py,s3.jsonl,s4_recheck.py,s4.jsonl,s5_min.py,s5.jsonl,mailbox.json,mailB.json,mail_B3_6af171b3abe30489b5e91da0.json}`