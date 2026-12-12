## 观测
- 27 个独立会话 id：全部 ^[0-9a-v]{26}$，650 字符里字符频次 12–29（均匀），无 w/x/y/z/大写，无 uid(10000)/时间戳(179x) 片段，25+/25 唯一。
- 旋转：同一 id 连续请求保持不变（rotated=False）。
- 合法但未知 id：服务端原样采纳、不换发（use_strict_mode=0），但会话为新建空会话 ⇒ clientData 恒 guest。
- 非法字符（'、<）：被拒并换发新的 26 位 id ⇒ 会话 cookie 确实被应用读取（阳性对照）。
- 三部署 cookie 属性一致：Domain=<host>、Path=/、HttpOnly、Secure、SameSite=Lax、会话级；8 次新会话只下发 hitpoints_sess_id，未见 hitpoints_cpanel_id。
## 结论
130 bit CSPRNG 随机 ⇒ 预测/穷举不可行；无会话伪造。仅存 fixation（需攻击者能写受害者 host-only 域 cookie）+ 登录表单无 CSRF token 的 login-CSRF 组合，需要受害者环境才能闭环。
## 复现要点
xvfb-run -a python3 <script>；Playwright chromium(headless=False, args=["--no-sandbox","--no-proxy-server","--disable-blink-features=AutomationControlled"])；先载入既有 cf_clearance(zone 级) 并等待 Turnstile 通过；每次请求串行 ≥3s。