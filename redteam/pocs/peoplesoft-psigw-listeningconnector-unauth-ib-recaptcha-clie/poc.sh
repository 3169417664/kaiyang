# 前置
- Oracle PeopleSoft HRMS 门户（登录 URL 形如 /psc/<site>/?cmd=login&languageCd=POR）
- 默认部署 PSIGW Integration Gateway；零账号 / 零 Cookie / 零 token
- 本机挂代理时 curl 必须 --noproxy '*'；用 HTTP/2

# 1) PSIGW 匿名可达
curl -sk --noproxy '*' --http2 -D - \
  "https://<HOST>/PSIGW/PeopleSoftListeningConnector"
判据：200 + body 含
  <TITLE> PeopleSoft Integration Gateway </TITLE>
  PeopleSoft Listening Connector ... Status: ACTIVE
（响应头若同时下发 nav_cookie / TSxxxx / az_asm_* ，说明已穿透边缘到源站）

# 2) 匿名 POST 被 Integration Broker 引擎解析（真实 IB MIME，不是 WAF 页）
curl -sk --noproxy '*' --http2 -D - -X POST \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'target=PSFT_HR' \
  "https://<HOST>/PSIGW/PeopleSoftListeningConnector"
判据：200 + Content-ID: PeopleSoft-Integration-Broker-Internal-Mime-Message +
<?xml version="1.0"?><IBInfo><Status><StatusCode>20</StatusCode><MsgSet>158</MsgSet>
<MsgID>10409</MsgID><DefaultTitle>Integration Gateway Error</DefaultTitle></Status></IBInfo>
（空 body 回同型 MsgID 10408）

# 3) IB 索引页匿名可读
curl -sk --noproxy '*' "https://<HOST>/PSIGW/"
判据：200 + <title>Integration Broker Index Page</title> + "This page left intentionally blank."

# 4) 登录 reCAPTCHA 仅前端校验
curl -sk --noproxy '*' -D - -X POST \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'timezoneOffset=0&ptmode=f&ptlangcd=POR&ptinstalledlang=ESP,POR,ENG&userid=zzqx7k2notexist&pwd=NotAValidPw!9&Submit=sign+in' \
  "https://<HOST>/psc/<site>/?cmd=login&languageCd=POR"
判据：302 → Location 含 errorCode=105（口令错误分支），且请求未带任何 g-recaptcha-response。
页面里 data-callback="fncLiberaBotaoLogin" 即 captcha 只负责解锁浏览器按钮。
注：换 2–3 个不同伪造身份（随机串 / 11 位数字 / 不存在邮箱）应返回同一 105，无用户名枚举分叉。

# 顺带提取的环境/组件标识
- Set-Cookie: <ENV>-443-PORTAL-PSJSESSIONID     → 环境名（如 PRDONB）
- JS: var portal = "EMPLOYEE"; var node = "HRMS";
- 页面/JS 中的内部组件名（如 ITAU_ONBOARDING.*、NUI_FRAMEWORK.PT_LANDINGPAGE.GBL）
- reCAPTCHA data-sitekey 与 data-callback

# 失败时的常见原因
- 返回 CDN/F5 拒绝页而非 IBInfo MIME → 边缘未放行该路径或被地域/风控拦，换直连或换出口
- Listening Connector 非 200 → 该环境未部署 PSIGW 或已下线
- 登录 POST 回 captcha 校验失败而不是 105 → 服务端已启用 captcha，本条不成立
- /psc/<site>/ 的 site 名（hr、employee、hrms 等）需先从门户入口确认，路径错会 404