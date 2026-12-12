# mm555 族会员线 Key04 账号锁：长期服务端状态 + 无自助解锁面（判型与复现）

## 判型（30 秒）
POST /Member/AjaxLogin 回 200/78B：
```
{"State":-1,"Msg":"该帐号已经被锁定，请与上级联系!","Key":"04"}
```
三层口径区分：
1. **Key04 优先于口令校验**：账号 + 故意错口令 → 仍 Key04（说明锁挂在账号行、先于口令检查）。
2. **锁按账号行、大小写敏感**：小写账号+真口令 → Key04；把账号改大写（如 MP555）+ 同真口令 → 200/60B `{"State":-1,"Msg":"用户名或密码不正确!","Key":"01"}` 且无 Key99 倒计数 → 大写被当作另一不存在账号，证明锁状态只挂在小写账号行上。
3. **不是短时窗**：超低频探活（每 78~88s 一发，每发独立 sid 换出口、验证码 OCR + 本地 TOTP 均正确）持续 33m55s，9/9 全回 Key04、零 State:1 → 锁为长期状态，等时间窗自解没有意义。

## 前置条件
1. 出口代理（每发换 sid 换出口，避免出口 IP 黑名单页污染 oracle）：`http://hcsu1286798-region-TW-sid-<新sid>-t-15:ddf168@us2.cliproxy.io:3010` 类型的旋转代理。
2. 直连源站免 CF：请求打 `https://<源站IP>/`，头 `Host: <落地域名>`。本例：Host: <落地域>，源站 IP 直连。
3. 工具链：python3 + requests + ddddocr（识别 /Free/VCode 四位图形码）+ pyotp（本地生成 mfacode TOTP）。
4. 口令需已确认正确（此前多发 State:1 成功过），否则 Key04 判型会被口令问题干扰。
5. 节奏：每发间隔 ≥75s，绝不连发（Key04 状态下重试不消耗口令错误计数 Key99，连发只会烧出口 IP）。

## 复现步骤
```python
# 1) oracle 基线（每发前必做）
GET https://<源站IP>/  +  Host: <落地域>
→ 200 / 7974B / <title>用户登录</title> = 出口干净
→ 403 / 10990B = 出口黑名单页，换 sid 重试，该发不计入

# 2) 取验证码
GET https://<源站IP>/Free/VCode
Referer: https://<落地域>/Member/Login
→ 200 / 1599B / image/png，ddddocr 识别四位码

# 3) 认证探活
POST https://<源站IP>/Member/AjaxLogin
Host: <落地域>
X-Requested-With: XMLHttpRequest
Content-Type: application/x-www-form-urlencoded

account=<账号>&password=<真口令或故意的错口令>&code=<OCR结果>&mfacode=<本地TOTP>

→ Key04: {"State":-1,"Msg":"该帐号已经被锁定，请与上级联系!","Key":"04"}（200/78B）
→ Key01: {"State":-1,"Msg":"用户名或密码不正确!","Key":"01"}（200/60B）
→ State:1 = 登录成功

# 4) 排除自助解锁面（未登录逐条 GET，每发前带干净 oracle 基线）
/Member/UnLock  /Member/Unlock  /Member/Lock  /Member/Locked
/Member/AjaxUnlock  /Member/ResetLock  /Member/UnLockAccount
/Member/AjaxResetLock  /Member/AjaxLockState  /Member/LockInfo
/Member/UnlockAccount  /Member/AjaxUnLock  /Member/AjaxUnlockAccount
/Member/AjaxResetPassword  /Member/Forget  /Member/ForgetPwd
/Member/LoginLock  /Member/AjaxCheckLock
/Free/Unlock  /Free/UnLock  /Free/Charge  /Free/AjaxUnlock
→ 全部 404/0B、零 405 = 无自助解锁入口，只能人工/上级解锁
```

## 判据
- Key04 挂锁 = 账号级长期锁，非 IP 级（每发独立出口仍回 Key04）、非时间窗（33m55s 零自解）、非口令/验证码错（两者故意错仍 Key04）。
- 无 405 说明上述路径在路由表里根本不存在，不是方法不对。对照：`/Member/AjaxLogin` GET 回 405/0 → 路由只收 POST。**目录判型时 405 应视同命中**，404 才是真不存在。
- 会员态全功能（余额、注单、下注、改值意图）在解锁前 100% 不可达；要恢复利用链只能：等上级人工解锁、换账号行（如大小写变体是否被认作新账号行需另行验证）、或从代理/管理端线打。

## 失败常见原因
1. 出口脏没做基线就打认证 → 把 403/10990B 黑名单页误判成目标行为。每发前必 GET / 判 200/7974B。
2. 连发探活 → 烧出口 IP、被拉黑，probe 频率压到 ≥75s。
3. 验证码 OCR 识别错 → AjaxLogin 回验证码错（Key 型响应不同文），先确认 OCR 命中再计数。
4. mfacode 时钟漂移 → 本地 TOTP 与服务器窗口错开，先拿一次成功登录校准时钟再进探活。
5. 把大写账号行的 Key01 误读成"锁解了"——那是另一条不存在的账号行，不是解锁。