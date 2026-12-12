适用条件：平台将授权码/平台口令同时用作注册卡密（card 字段），且验证码为自研 SVG。

判据：
1. GET / 下发固定 Set-Cookie: tk=<静态值>（两次请求值相同=共享口令）
2. POST /api/user {"action":"captcha"} 返回 JSON{ id, svg }，svg 内 <text> 节点即明文字符
3. register 参数：{"action":"register","username","password","card","captcha","cid"}；card 格式错报"卡密格式不对"，已用报"该卡密已被使用（一人一码）"
4. 登录态=cookie us=<register 返回的 token>；带 us 后 /api/control、/api/settings 写面即通

坑：
- 写类接口鉴权不一致：module/toggle、priority/one、betset、tg/proxy/save 仅凭共享 tk 即可未授权写；control/settings 需 us 登录态——测鉴权边界时逐个接口单独验，别套用同一结论
- tg/probe 做 SSRF 回显探测需目标装 python_socks，缺库时返回"代理库不可用"，该通道证否
- 测未授权写有业务副作用，写完必须恢复原值（toggle 回 false 等）
- SVG 验证码直接 re.findall(r'<text[^>]*>([^<]*)</text', svg) 拼接即可，无需 OCR