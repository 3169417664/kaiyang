【结论：loginType=2 并不跳过 1124 极验门，1128 是排在极验门之前的字段级校验档】

【机理（首次实测坐实）】member/login 的校验顺序是：
  ① 逐字段必填校验（1128）→ ② 滑动拼图极验门（1124）→ ③ 真实的短信码/口令比对
loginType=2 只有在【captcha 字段为空】时才停在 1128；一旦 captcha 有非空值，立刻推进到 1124。所以 1128 不是「绕过极验」，而是「还没走到极验」。

【字段名（这是历史上该路判不出档位的真因）】bundle 原文 loginPayload 构造：
  case phoneCode: r.phone=f.value, r.captcha=e.phoneCode
  case phonePass: r.phone=f.value, r.userpass=e.userpass
  case emailCode: r.email=p.value, r.captcha=e.emailCode
  case emailPass: r.email=p.value, r.userpass=e.userpass
  default:        r.username=e.account, r.userpass=e.userpass
→ 短信/邮件验证码字段名 = captcha；口令字段名 = **userpass**（不是 password、不是 passwd）
→ KB#572 在 siteCode 3531 试的 smsCode/code/verifyCode 等 15 个候选全是错名，服务端读到的是空 captcha，因此永远停在 1128「短信验证码不能为空」——那不是绕过极验门。

【实测证据（siteCode 1932, 8 发, 逐发落盘）】
· loginType:2 + phone=19900000001 + captcha:'000000'      → 200/94B  {"errorCode":41001124,"code":1124,"msg":"cff289689d0273ca771b5c1ef63dc8db"}
· loginType:2 + phone=19900000001 + captcha:''            → 200/110B {"code":1128,"msg":"短信验证码不能为空","extra":{"prompt":1}}
· loginType:2 + phone:''          + captcha:'000000'      → 200/104B {"code":1128,"msg":"手机号不能为空"}
· loginType:1 + 无 username                               → 200/104B {"code":1128,"msg":"用户名不能为空"}
· loginType:1 + username + password/passwd(双键错名)       → 200/101B {"code":1128,"msg":"密码不能为空"}  ← 错名即空值
· 随机 action                                              → 404/9B "Not Found"
· 畸形密文                                                 → 200/74B {"code":41002006,"code":2006,"msg":"参数异常"}
四档字节级分离；全部 200 响应均带 x-env-go-biz-member-center-v2:0（真进业务 handler）。

【1124 挑战 id 是跨接口/跨站点的固定常量（高价值线索）】
msg 里的 32hex 在三个不同来源完全一致：cff289689d0273ca771b5c1ef63dc8db
  · 本站 siteCode 1932 member/login（本轮，loginType=2 首发与重放，间隔 ~2.5 分钟）
  · 本站 siteCode 1932 member/register 本体（fact 26709，另一意图，约 15 分钟前）
  · KB#572 记录的 siteCode 3531（完全不同的站点）member/login 实测值
→ 该值不是每请求随机、不是会话绑定、甚至不是站点绑定，而是硬编码常量。
→ 可测假设（尚未实测）：若服务端不校验 geetest 通过产物与该 challenge id 的绑定关系，则可用固定 challenge id + 自造 validate/seccode 伪造通过 1124。需先从 bundle 还原 geetest 结果字段名（geeToken / lot_number / captcha_output / pass_token / gen_time 等——注意 KB#572 在 3531 已试过 geeToken 与极验4 字段组共 24 变体恒 1124，但那是在【字段级校验可能未全过】的前提下测的，需重新在 captcha/phone 正确命中后叠加测）。
→ 同型旁证：fact 26478 在 agent 面 importStranger 观察到另一个固定挑战 id a85589d7cec863339cff239c6e747280（41061119 门），跨 2.5 小时/30+ 发恒定——同一模式，说明极验门用的挑战 id 全线固定。

【安全边界】captcha 全用自造值、未触发任何短信发送接口、未枚举真实短信码/口令。