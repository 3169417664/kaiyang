## 判据
登录页 JS 在客户端生成验证码答案并写入隐藏域（常见名 sjs/checknum），验证码图 URL 带该参数（code.aspx?sjs=xxx），图像内容即该值；或 err_() 客户端比较 captcha==sjs。满足任一即验证码对自动化零防护。

## 打法（WebForms 面板通用）
1. GET 登录页 → 解析 __VIEWSTATE（+__VIEWSTATEGENERATOR）与表单字段名；
2. POST 回同页：__EVENTTARGET=<提交按钮id>&__VIEWSTATE=<GET取>&__VIEWSTATEGENERATOR=<GET取>&<user字段>&<pwd字段>&captcha=<自选4位>&sjs=<同一4位>；无需 OCR；
3. 解析响应 alert() 文案做 oracle：区分「用户不存在 / 密码错误」两类分支 → 先枚举用户名，再对存在账号跑小字典（单线程 0.5-1s 限速）；
4. 对照实验必做：篡改 __VIEWSTATE 重发 → 若 500（MAC 校验失败）证明正常 POST 确实进入 handler，回显是业务分支而非统一错误页；否则脚本可能自嗨。

## 坑
- 平台代理可能对该站 TLS 握手失败：requests trust_env=False 直连，curl 加 --noproxy '*' + --resolve 域名:443:源站IP；
- POST 缺 __VIEWSTATE 时 WebForms 不触发按钮事件，页面原样回显（看似登录被拒实为空操作），务必先 GET 取状态；
- 会话型鉴权（ASP.NET_SessionId + 服务端 Session）不可用伪造 Cookie 绕过，与「Set-Cookie EmployeeId=<用户名>」的弱 Cookie 面板要区分测试。

## 实测锚点
2026-11-04 frb.fenrunbao.cn：65+ 次伪造验证码登录尝试零拦截零锁定；篡改 VS → 500 对照成立；52 个候选用户名全部「没有此帐号」。配套脚本模式见 ARTEX conv-284/frb_exploit/brute.py（enum/crack 两模式）。