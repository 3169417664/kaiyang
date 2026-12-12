# yubit /mapi/user/public/v1/email-code-send-en：发码频控按 (邮箱, email_type) 分桶 → 换场景绕过

## 一、结论

发码接口 `POST /mapi/user/public/v1/email-code-send-en` 的成功发码频控
（拒绝时 `{"code":20012016,"data":"","message":"operation too frequent"}`）
计数键为 **(规范化邮箱, email_type 业务场景)**，每键每窗口只允许 1 次成功发码。
窗口实测 **>60s 且 ≤90s**（+90s 同场景恢复 code:0）。

| 维度 | 是否可扩容 | 实测现象 |
|---|---|---|
| `email_type`（场景值） | **是** | find_password 成功 5.5s 后换 login_code 仍 code:0；再换回 find_password 立即 20012016 |
| `platform` 请求头 | 否 | h5 / ios 均 20012016 |
| `X-Forwarded-For` | 否 | 203.0.113.77 仍 20012016 |
| CDN 边缘 IP（EdgeOne 回源） | 否 | 换出口/回源 IP 不解除 |
| 邮箱大小写 | 否 | 大写成功后再用小写同场景 → 20012016（被规范化进同一桶） |

已验证场景值：`email_type_find_password`、`email_type_login_code` → **2 个场景 = 2 倍额度**。
其它场景值（注册/绑定等）未逐一验证，复用前需自行实测确认。

叠加缺陷：**v1 对未注册邮箱也回 `code:0 success`**，
而 `POST /mapi/user/public/v2/code-send-en` 对同一邮箱回
`{"code":20012022,"message":"the email is unregister"}`。
即 v1 的 success 不能证明地址有效/已注册，可对任意（不限数量的）邮件地址发起投递。

## 二、前置条件

1. 目标 443 可达；请求无 Cookie、无登录态。
2. **每个请求一枚新鲜极验 v3 validate**（一次性）：
   ```
   GET /mapi/user/public/v1/captcha-info?type=geetest&login_name=<md5(email)>
   → gt / challenge
   ```
   用 headless Chromium 跑 geetest v3 解出 `geetest_validate` / `geetest_seccode`。
   实测该 validate **不校验 login_name** 绑定，可用任意 email 预先备货。
3. 请求体为前端 RSA 公钥加密信封：`{"data":"<base64(RSA-OAEP(...))>"}`，
   公钥取自前端 chunk（`publicKeyPEM-prod`），`Content-Type: application/json`。
4. 通道：EdgeOne 回源 IP + `Host: <目标域名>` + `Connection: close` 更稳；
   串行 ≥5s，过快会先撞边缘 403/567 挑战（那是边缘层，别当成应用频控）。

## 三、复现步骤（四发定型）

### P1 首封成功 → 该桶进入冷却
```
POST /mapi/user/public/v1/email-code-send-en
Host: <TARGET>
Content-Type: application/json
Connection: close

{"data":"<RSA-OAEP({
  \"captcha_type\":\"geetest\",
  \"geetest_challenge\":\"<...>\",
  \"geetest_validate\":\"<...>\",
  \"geetest_seccode\":\"<...>\",
  \"email\":\"<自控邮箱>\",
  \"lang\":\"en-US\",
  \"email_type\":\"email_type_find_password\"
})>"}
```
期望：`HTTP 200 {"code":0,"data":null,"message":"success"}`

### P2 只改 email_type → 同窗口第二封成功（绕过点）
同 P1，同邮箱，`email_type` 改为 `email_type_login_code`，换一枚新 validate，间隔 5~10s。
期望：`HTTP 200 {"code":0,"data":null,"message":"success"}`
⇒ 桶键含 email_type，场景切换=独立配额。

### P3 改回原场景 → 被拦（阴性对照，排除"窗口已过期"）
同邮箱、`email_type` 改回 `email_type_find_password`，再换新 validate。
期望：`HTTP 200 {"code":20012016,"data":"","message":"operation too frequent"}`
⇒ 原桶仍在冷却，P2 的成功只能由「换桶」解释。

### P4 维度对照（证明不可扩容）
首封成功后，在原场景上分别尝试：
- `platform: h5`（+19~41s）
- `platform: ios`（+60s）
- `X-Forwarded-For: 203.0.113.77`
- 邮箱大写变体（大写先成功，紧接着小写同场景）
- 换 CDN 回源/出口 IP

期望全部 `20012016`；等到 +90s 再发同场景 → `code:0`
（据此界定额度为「1 次/桶/60–90s」）。

### P5 v1 未注册邮箱行为
对同一自控**未注册**邮箱：
```
POST /mapi/user/public/v1/code-send-en   → {"code":0,"message":"success"}
POST /mapi/user/public/v2/code-send-en   → {"code":20012022,"message":"the email is unregister"}
```
⇒ v1 无条件回 success，success 无账号存在性含义。

## 四、影响与定量（不要吹大）

- 单地址投递量 = `地址数 × 场景数 × (1 封 / 60–90s)`，地址数量无上限（v1 不校验注册态）。
- 单点危害低（low）：无凭据泄露、无接管；真实面是**邮件轰炸/骚扰**、
  以及把验证码邮件流当作可放大投递通道，掩盖针对特定邮箱的真实发码行为。
- 可与同族 /mapi 的验码/找回链组合使用：发码侧扩容只影响投递量与噪音，
  不会放大验码尝试次数（那部分见「platform 头分桶」条目）。

## 五、修复视角

- 频控键只用服务端可信维度（规范化邮箱 + 真实客户端来源），
  不要把客户端可控的 `email_type`、`platform`、XFF 放进桶键。
- 发码成功响应应与「地址是否存在」解耦，但同时避免 v1/v2 行为不一致：
  要么统一回模糊 success，要么统一拒未注册地址并保持恒定耗时。
- 建议在邮箱维度做全局配额（跨场景共享），并对同一地址的跨场景连发做聚合限速。

## 六、常见失败原因

1. **复用同一枚 validate** → 验证码错误，看起来像频控假阴性；每次请求必须新解一枚。
2. 把 EdgeOne 403/567 挑战当成应用层频控（20012016）：边缘层限速降频即可，不计配额。
3. 用 RSA PKCS#1 v1.5 / SHA-1 OAEP、或明文不分块 → 解密失败，回包进不到频控分支。
4. 只在同一 email_type 连发，看到 20012016 就下「有频控、不可打」的结论 —— 漏掉场景维度。
5. 用大写邮箱/换 XFF/换 platform 试图扩容 → 全部 20012016，被规范化或不在桶键内。
6. 对照间隔太短（<5s）或太长（>90s）→ 判据错位；同一轮内保持 P1→P2→P3 在 20s 内完成。

## 七、证据位置

- finding_id=319 / task#10，2026-11-18 15:40–16:15 UTC
- `/opt/artex/data/tasks/10/i6688/{gen.jsonl,probe.jsonl,send.jsonl}`
- 脚本：`solve_many.py`（批量解极验）、`fire.py`（发码）、`precollect.py`（预取 validate）