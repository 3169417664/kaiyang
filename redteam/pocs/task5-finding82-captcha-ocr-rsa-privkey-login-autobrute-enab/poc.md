# task#5 结论：联盟后台登录可全自动爆破（两道防线失效）

- 目标：https://aff.nova88101.net/Auth/SignIn（源站 98.98.65.50，Host 头 + --resolve 访问；站点有地域围栏）
- 结论状态：**爆破通道成立，未取得有效凭据**（finding#82 确认的边界）

## 成立的三段事实
1. 会话与 antiforgery：GET /Password/Index 拿 `__RequestVerificationToken`，无登录即可。
2. 验证码非真防线：/Auth/CaptchaImage 返回 65x26 PNG，灰度+放大+归一化+阈值 + tesseract 白名单可识别；实测第 19 轮命中 '5642'。
3. 登录体可离线构造：页面隐藏字段 id="PublicKey" 是 RSA **私钥**（kb#686），用它导出公钥加密 `u=&p=&t=` 得到 LoginInfo，无需浏览器。

## 判据
- `"IsOk":false,"Message":"Wrong username or password."` → 验证码通过，凭据错，继续试。
- 验证码相关错误 → 本次 OCR 未中，换图重试（不要误判为通道失败）。
- `"IsOk":true` / 302 进后台 → 命中。

## 未完成项 / 下一步
- 尚无任何有效联盟账号口令；也未测到账号锁定或验证码失败上限（现有证据未显示限制）。
- 若后续拿到联盟后台会话，应走联盟后台内自身权限面（提现/返佣/下线数据），不要回到这条链路重打。

## 关联条目
- 私钥泄露检测与提取：kb#686
- 可复用自动化脚本（OCR + 离线 LoginInfo 构造 + 循环）：kb#690