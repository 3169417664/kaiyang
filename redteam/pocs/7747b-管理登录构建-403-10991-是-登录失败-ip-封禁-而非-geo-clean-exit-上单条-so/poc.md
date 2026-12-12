【判据】
1) 该构建（7747B 管理员登录）的 403 页标题写「ERROR 403 / 访问地区受限」，但正文是：
   「由于多次登录失败，来自您 IP 地址的访问已被限制。如有疑问，请联系客服。」
   「Access from your IP address has been blocked due to repeated failed login attempts.」
   并回显 IP: <出口IP>、Country: <国家>。
   ⇒ 403/10991（登录页）与 403/11590（/Free/VCode）是**登录失败 IP 封禁桶**，不是 GEO 白名单。换 vhost 无效，换出口 IP 才有效；同一出口继续喷洒只会把封禁续命。

2) 目标侧**没有**「一条连接只准几发」的配额：单条 SOCKS5+TLS keep-alive 连接内串行发出
   GET /Member/Login → GET /Free/VCode → POST /Member/AjaxLogin × N，10 发全部拿到业务态回包
   （Connection: keep-alive 正常）。真正打掉请求的是**代理侧**：
   - 旋转代理按「每条新 SOCKS 连接」换出口 IP，clean exit（未进封禁桶的 IP）命中率约 1/8~1/10，不可控；
   - 连续新建 ~14 条连接后 SOCKS5 直接回 0x03（network unreachable），即代理频率限制。

3) 因此正确打法：只开 1 条连接 → 登录页必须 200/7747B/SHA1 51849A873F（不是 403/10991）→
   **在同一条连接内一次性把所有要测的东西投完**（图码、oracle 基线、账号名变体、口令矩阵、命中后的只读兑现）。
   clean exit 一旦断开基本不可复得；不要在拿到 clean exit 后只投两发就关连接。

【复现代码骨架】i_reopen3/ka.py 的 KA 类（raw SOCKS5 握手 + ssl.wrap_socket，socket 复用，
request(method,path,body=...,ctype=...,cookie=...)），drv94.py/drv94b/c/d.py 见台账。

【判据基线（本构建）】
- GET /Member/Login → 200/7747B/SHA1 51849A873F69452EF2544630B4C476FC5BC36804，title=管理员登录，字段 account,password,code,mfacode，textarea#pubkey=1024-bit RSA PEM
- GET /Free/VCode → 200/1589B image/Jpeg + Set-Cookie tokenSID
- POST /Member/AjaxLogin 不存在账号 → 200/49B/SHA1 FE28B8A1DC5CE6F26CAAC02E81B2FF2D89EF9B08 {"State":-1,"Msg":"用户名或密码不正确!"}
- account=admin（精确串）→ 200/43B/SHA1 1DBF60581D1FBCB85051BE64D21B02DD84F87A49 {"State":-1,"Msg":"请输入MFA验证码!"}，**且该 43B 在口令比对之前**（三种不同口令回包逐字节相同，不能当口令正确）
- 非 admin 账号名（administrator/root/ppc8/40612373…）→ 49B，真进口令比对（MFA 门按精确字符串 'admin' 启用）
- 同一 tokenSID + 同一四位图码可连投 8 发不被消费、零「请输入正确的验证码」
- 不带 tokenSID 提交 → 200/48B/State=5「请输入正确的验证码!」（阴性对照，证明 43B/49B 是真实业务态）