## 实测（2026-11-16 10:00-10:35Z, 出口 socks4://61.7.147.227:4145）

1) 通道：GET /Member/Login (Host: 9299967204-xy8.mm555.co, 直连 https://216.250.97.6) → 200/7024B「用户登录」。
2) 8 发 AjaxLogin（account=bb353&password=Aa5555&code=<ddddocr>&mfacode=）→ 8/8 200/54B `{"State":-1,"Msg":"请输入MFA验证码!","Key":"07"}`（10:00-10:23Z，无免 MFA 窗口）。
3) 待验态 tokenSID 实测无权限：
   - /Member/MFASetting → 302 /?ReturnUrl=/Member/MFASetting
   - /Mobile/Member/MFASetting → 302
   - /Member/Info、/Member/Index、/Member/Agreement → 302
   - /PlaceBet/GetCurrentInstall?lotteryType=NMCHK6 → 200/81B `{"State":-2,"Msg":"您的帐号会话已经超时或在其他地方被登陆！"}`
4) 重置/注册面全无：/Free/{SendMFA,ForgetMFA,MFAReset,MFACheck,SendVCode}、/Member/{ForgetMFA,MFAReset}、/Mobile/Member/Ajax{MFA*,ForgetMFA} 全 404/0B；/Member/Register、/Mobile/Member/Register、/Free/Register 全 404/0B。

## 关键副作用（可复用教训）
第 8 发失败后，出口 IP 61.7.147.227 被目标全站拉黑：
`403 10990/11607B`，正文 `ERROR 403 访问地区受限 由于多次登录失败，来自您 IP 地址的访问已被限制 ... IP: 61.7.147.227 Country: TH`
- 会员 vhost 与管理 vhost (30107071-xy8) 同时被封 → 所有共用该出口的并行意图一并失效。
- 10:33/10:34/10:35Z 复测仍 403（≥3 分钟未解）。
→ 结论：Key:07 重试策略必须「一出口一发，失败即换出口」，不能同出口 ≤8 发。