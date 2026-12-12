# yopmail reader (headed Chrome + CDP) - verified 2026-11-15

## 失效面（不要重试）
- GET /api/mails?login=box           -> 404 0B
- GET /en/inbox?...yp=&yj=&r_c=      -> 400 0B  (cookie 会话 + 会话化 yp/yj 也不行)
- GET /en/mail?b=&id=&r_c=<他会话>    -> 400 / 515B
- GET /en/print/msg?b=&id=           -> 404 0B
- 移动 UA / Sec-Fetch-* / Referer    -> 仍 400

## 参数标定
- 登录：GET /en/ 取 <input name="yp" id="yp" value="s_AQ...">；POST /en/ {login, yp} -> 200 /en/wm + cookies yc/yses/compte/ywm
- yj：未登录 /ver/9.9/webmail.js 里是固定 s_AQFbXSLdBdonvvmwJKYs6N6X-rmHoylWGkZCUVtg；带 cookie 再拉会变成会话专属值
- inbox iframe 真 URL：/en/inbox?login=<box>&p=1&d=&ctrl=&yp=s_AQ..&yj=s_AQ..&v=9.9&r_c=<Turnstile 1.xxx>&id=&ad=0
- mail URL：/en/mail?b=<box>&id=m<mailId>

## 可用面（headed Chrome + CDP）
1) chrome.exe --remote-debugging-port=9466 --user-data-dir=<udd> --no-proxy-server --disable-blink-features=AutomationControlled
2) Page.navigate https://yopmail.com/en/?login=<box>  (等 r_ok=true)
3) 列表：document.getElementById('ifinbox').contentDocument.querySelectorAll('.m')  (id = 邮件 id)
4) 开信：ifinbox.contentWindow.g(m)   // 不要调父页 g()
5) 正文：document.getElementById('ifmail').contentDocument.body.innerText
6) 轮询：父页 r() 刷新列表；码正则 (?<!\d)\d{6}(?!\d)

## 端到端实测
BitradeX uid 80505052808：getFaCheckItem(202) -> doSendCode(codeType=STAKE_INNER_TRANSFER,msgType=2,faCheckId) -> code:0
4s 后新信 subj "BitradeX.com 转账验证码" from service@cs-otp.bitradex.biz -> 码 360278（10 分钟有效）