## 现象
同一个 URL、同一分钟、同一出口：
- UA 为 Chrome/130（或 curl 默认）→ `403` / `919B` / `403 ERROR ... Request blocked.` / `server: CloudFront`
- UA 为 `Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)` + `Connection: close` + `Accept-Encoding: identity` → `200` / `19557B` / `server: istio-envoy` / `x-powered-by: Express`

直连与平台记录代理两条出口都复现同一差异，因此不是出口 IP 限速。

## 结论
CloudFront 前置层按 User-Agent 白名单放行搜索爬虫；非白名单 UA 统一 403。凡在此类目标上得到 403/919B，不能用它作为「路径不存在」「越界被拒」「IP 被封」的判据。

## 复用要点
1. 任何阴性结论都要在 Googlebot UA 下同窗口复测一次。
2. 历史流量里若存在成功请求，先看它的请求头（UA/Connection/Accept-Encoding），照抄最快。
3. 若 Googlebot UA 也被拦，再试 bingbot、Googlebot-Image、`Accept-Language: en-US`，一次只改一个变量。
