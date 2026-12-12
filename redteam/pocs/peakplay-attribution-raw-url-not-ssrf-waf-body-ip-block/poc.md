## 结论
- attribution.raw.url **不是** blind SSRF。register（201 {"accountCreated":true}）与 session/open（200 sessionToken）接受任意 http(s) 域名字面量 URL，无白名单校验，但服务端不发生 HTTP 抓取：两个独立 webhook.site OOB token 在 5-7 分钟内轮询零回调（其中一个 token 先用本机自测请求验证过记录链路正常）。
- ALB 前置 **AWS WAF** 对请求体里的 IP 字面量 URL 做拦截：http://169.254.169.254/latest/meta-data/iam/security-credentials/、http://10.255.255.1/、https://1.1.1.1/ 均 → 403 / 520B / server: awselb/2.0（AWS 默认块页，含 "a padding to disable MSIE and Chrome friendly error page"）；同端点换 https://example.com/ 或 https://<uuid>.webhook.site/ → 201。属防御，非漏洞；含义：即使后续出现 SSRF，明文内网/元数据 IP 载荷会在边缘被拦，需域名/DNS 绕过。

## 复现要点
- 直连：curl --noproxy '*' -k --resolve play.peakplay.com:443:44.206.54.23 -A '<浏览器UA>' -H 'Host: api.peakplay.com' -H 'Site-Domain: play.peakplay.com'。
- 会话链：Firebase accounts:signUp（players 项目 key）→ POST /player/account/register（body 必含 authKey/name/attribution.raw.url）→ POST /player/session/open（authenticationMethod=firebase, firebaseToken, userType=player, attribution.raw.url）。
- OOB：POST https://webhook.site/token 取 uuid；注入 https://<uuid>.webhook.site/canary-register-9880；用 curl --noproxy '*' https://webhook.site/token/<uuid>/requests?sorting=newest 查记录（经平台代理偶发 000/500，直连更稳）。

## 未覆盖/回捡条件
- 仅验证 HTTP 层；DNS-only 触发（服务端只解析不发请求）未测（dnslog.cn 本机不可达）。若未来要看，用自控 DNS 日志重测一次即可。
- attribution.raw.url 是否落库未确认（GET /player/account 不回显 attribution）；若归因后台渲染该字段，存在 stored-XSS 理论面，-ops 路由对 player 全 403，未验证。
