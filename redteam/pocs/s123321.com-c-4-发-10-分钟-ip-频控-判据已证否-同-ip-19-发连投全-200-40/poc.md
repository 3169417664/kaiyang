# 负向情报：s123321.com /c/* 的两个常见误判

## 1. 「4 发/10 分钟/IP 频控」不成立
证据（task#19，2026-11-06 11:43:15~11:44:58，Windows 执行机 + http.client 直连，无代理）：
- 19 发连续投递，间隔 3~5s，全部 HTTP 200：
  GET / 592B；POST /c/la +plain 空体 → 200/4B（08a09c01=20000）；
  POST /c/oa +plain 三发 → 500/0B；POST /c/we +stateless 四发 → 200/16B 同形；
  POST /c/u、/c/f 各三发 → 200/117B（code=40000 密码强度不够）；POST /c/l form 两发 → 200/678B。
- 结论：不存在「4 发就 4xx」的频控；旧条目里把 403/空体解释成频控打穿会误导复测。

## 2. 403 的真实形态：path-scoped 策略，不是 WAF 全站拦截
证据（同日 12:19:43~12:20:08，同机同 UA 模板）：
- GET / 三发 → 200 / 225B（「首页/欢迎光临」页）；
- POST /c/la 三发（+plain 空体、+ab、带 ?_=&t=）→ 403 / 43B，三发逐字节同形：
  `{"success":false,"error":"无权限访问"}`，Content-Type: application/json; charset=utf-8，Server: cloudflare。
- 说明：拦截器按 `/c/` 路径生效；CF 原生拦截页是 text/html + Attention Required，与本形态不同。
- 未定性项：该 403 是否按来源出口 IP/地区判定。同一轮 cf_ray 出现 -NRT（GET /）与 -SIN（/c/la），平台出口 45.32.109.185 且有漂移迹象 ⇒ 需用从未打过该站的出口做单发判定。

## 3. 正确的复测判据（省请求）
1 发定性：新出口 → POST /c/la `Content-Type/Accept: application/x-protobuf+plain`、空体、带 `?_=<ms>&t=<ms>`。
- 200 且 body=`08a09c01` ⇒ 之前的 403 属 IP 级，直接在该出口上做主线；
- 403/43B ⇒ 头/区域策略，换地区或等时间窗，别在同一出口继续加发；
- GET / 同时 403 ⇒ 才是整出口封禁。

## 4. 客户端（166.exe）取证提示
166.exe 依赖 MihaZupan.HttpToSocks5Proxy + EO.WebBrowser + SuperSocket + Google.Protobuf ⇒ 官方客户端大概率经 SOCKS5 出网，服务端可能按来源网络特征判定。但 166.exe 的 UTF-16 串表（5.2MB）与 ASCII 串表里检索 protobuf/User-Agent/Bearer/X-Requested/Content-Type/charset/keep-alive/X-Client/Channel/Referer 全部零命中 ⇒ 不要凭想象拼「官方 UA/自定义头」；要真实头必须反编译 HTTP 构造点或抓官方客户端流量。