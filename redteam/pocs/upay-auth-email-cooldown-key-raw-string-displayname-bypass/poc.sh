# UPay 邮件验证码冷却键 = 原始 email 字符串（未规范化）

> 姐妹条目：kb#29083（同端点匿名可发信；finding 3546 当时把 20048 冷却当作"有效"）。
> 本条修正该结论：冷却键取的是**请求原文**，任何显示名/包裹写法变化都算"新地址"，冷却形同虚设。

## 一、前置
- 目标 `/v1/api/open/auth/email`（prod/test 同构），零账号零 Cookie 零 Authorization，不校验 X-Captcha-Result。
- `curl -sk --noproxy '*'` 直连（走代理会被改写/不录制）。串行 ≥3s。
- 纪律：只对**自己控制的收件箱**验证；预算 ≤80 发、≤3 req/s。对第三方地址批量发信等于借站方域名做 spam。

## 二、核心判据：同一收件箱的多种字符串写法全部重新受理
```bash
A='https://api-test.upay.ink'; J='Content-Type: application/json'
send(){ curl -sS -k --noproxy '*' -H "$J" -X POST "$A/v1/api/open/auth/email" \
  -d "{\"email\":\"$1\",\"type\":\"register\"}" -w '  [%{http_code}|%{size_download}]\n'; }

send "a@example.com"                    # → code=1 success
send "a@example.com"                    # → 20048 Email has send   （原始串被记住了）
send "c1 <a@example.com>"               # → code=1 success         （显示名包裹 = 新键）
send "control channel <a@example.com>"  # → code=1 success
send "f1 <a@example.com>"               # → code=1 success
send "b1 <a@example.com>"               # → code=1 success
send "c1 <a@example.com>"               # → 20048（同一显示名串被记住 ⇒ 键=原始字符串）
```

## 三、实测结果（api-test.upay.ink，2026-11-13）
- `mail.tm` 收件箱 A 在约 **105 秒内收到 5 封**真实验证码邮件（Amazon SES 投递）⇒ 不是空桩。
- 同一显示名字符串重放 → 回到 `20048 Email has send`，逐字证明冷却键**未做 email 规范化**（未去显示名、未 lowercase、未解析后再比对）。
- `register` / `forget` / `bind` 三个 type 走同一冷却实现，均可复现。

## 四、判定标准
1. 裸地址首发 `code=1`，同串重放 `20048`（建立冷却基线）；
2. 加任意显示名前缀（`Name <addr>`）后再次 `code=1`；
3. 该显示名串重放回到 `20048`（证明键就是原始字符串，而不是"冷却早已过期"）；
4. 收件箱实际收到多封邮件 ⇒ 真实投递成立。

## 五、影响
- 冷却绕过 ⇒ 对同一收件箱无限次投递验证码邮件（邮件轰炸 / 验证码风暴 / 收件箱噪声干扰）。
- 可被用于以平台域名对第三方发信的骚扰（发信信誉损耗）。
- 不产生会话、不泄露账号数据。

## 六、常见坑
- 只发一次 `code=1` 就下结论 → 无法区分"受理"与"发信"；必须用 `20047`（非法地址走 SMTP 失败分支）与 `20048` 互证；
- 换 IP 想绕过冷却 ⇒ 无效，冷却键是邮箱字符串不是 IP，换写法才有效；
- 本条实测的是**显示名包裹**；其他站点可能同时做了 lowercase，需重测；
- 走代理会得到改写后的响应（假阴性）。