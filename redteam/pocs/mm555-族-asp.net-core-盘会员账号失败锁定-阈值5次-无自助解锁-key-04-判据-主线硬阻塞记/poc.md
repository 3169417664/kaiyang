# mm555 族盘 会员账号失败锁定（阈值5次）→ 无自助解锁：Key:04 判据与阻塞判定

## 现象与判据
登录接口 `POST /Member/AjaxLogin`（体：account / password / code（图形验证码） / mfacode（TOTP））在账号处于锁定态时，无论口令与 MFA 是否正确，一律返回：

```
200 {"State":-1,"Msg":"该帐号已经被锁定，请与上级联系!","Key":"04"}
```

要点：
- 锁定是**账号级、服务端持久**的：换出口 IP（每次换 CliProxy sid）、换会话、正确口令+有效 TOTP 都无法绕过，响应逐字节相同。
- 前台**没有任何自助解锁入口**（无「忘记密码」「自助解锁」「联系客服解锁」可达路径），文案明确「请与上级联系」→ 只有代理/上级或后台运营能解锁。
- 旧 tokenSID 会话全部同步失效：GET /Member/Info → 302 → /?ReturnUrl=/Member/Info，GET / 回 7974B 未登录首页。
- 会员线（如 xxx-xy8 域名）不含后台控制器：GET /Agent/Index、/System/Index 均 404/0B → 后台权限必须从管理线域名（yyy-xy8 一类）打。

## 完整复现流程

### 前置条件
1. 执行机：Linux，python3 + ddddocr + pyotp/hmac（TOTP 计算用 hmac 也行）。
2. 出口：CliProxy TW 出口，**每次请求换 sid**（避免 IP 黑名单干扰判据）；每轮登录前先打 oracle 验出口干净。
3. TOTP 种子（本目标会员账号绑定）：`GEZTSMBRG5QTEY3CMUZTIZJSMI4TANJSMRTGIYRXHA4DIMZUMIYQ`（base32）。
4. 账号 / 口令：用已掌握的真实凭据（本例 mp555 / 真口令）。
5. 网络路径：源站 IP 直连 + Host 头路由（本族通用手法，绕域名级代理/WAF）：直连源站 IP，Host 填线路域名。

### 步骤
1. **验出口干净（oracle）**：GET https://<源站IP>/ ，Host: <线路域名> → 预期 200 / ~7974B / title「用户登录」。若返回 IP 黑名单页/挑战页，先换出口再继续，否则后面全是假象。
2. **取验证码**：GET /Free/VCode → ddddocr 识别（识别失败就重取，别硬提交）。
3. **算 TOTP**：当前时间窗的 6 位码。
4. **登录**：
```
POST https://<源站IP>/Member/AjaxLogin HTTP/1.1
Host: <线路域名>
Content-Type: application/x-www-form-urlencoded

account=<账号>&password=<口令>&code=<ocr结果>&mfacode=<totp>
```
5. **判读**：
   - `{"State":1,...}` → 锁已解除（本结论作废），立刻续做主线（下注/改值/会话测试）。
   - `{"State":-1,"Key":"04","Msg":"该帐号已经被锁定..."}` → 账号锁定态，见下。
   - State=5 → 验证码错，重取重试；-1 且要求 mfacode → TOTP 错/窗口漂移。

### 复核口径
连发 ≥2 次（新 sid、每发先验 oracle），10/10 逐字节相同 Key:04 才能定「锁定且非我方触发」；只打 1 发就下结论容易被「单次 IP 黑名单/风控页」骗。

## 常见失败原因排查
- **误判成锁**：出口 IP 被拉黑时有些盘回统一错误页，必须先用 GET / 的 200/7974B oracle 排除。
- **验证码错被当成锁**：State=5 与 Key:04 文案不同，先看 Key 再看 Msg。
- **TOTP 窗口漂移**：本机时间偏差 >30s 时 mfacode 全错，先 ntpdate 再打。
- **以为有自助解锁**：前台没有解锁/找回路径，别在会员线上浪费时间找「忘记密码」。
- **老 token 想续命**：锁定会把既有 tokenSID 全部踢失效，不要指望历史会话复活。

## 对打同类盘的复用结论
1. mm555 族（ASP.NET Core 单体盘）账号失败阈值约 5 次，锁定后无自助解锁 → **不要对会员主账号跑字典/爆口令**，错 5 次就把唯一凭据锁死，直接把主线（下注改值、会话测试）堵死。要用就一次到位真凭据；爆破请打管理线或先注册新号。
2. 主线被锁死时，目标「拿下后台/改值」应切换到管理线域名（/Agent、/System 控制器所在线路）。
3. 判到 Key:04 后的正确动作：停手、记录、换攻击面，而不是继续重试（每次重试都在加深风控画像）。