【现状（2026-11-10 复测）】
1) aivora.com 根域 A=101.44.168.59/101.44.168.105 已**不是源站**，而是老 CCDN 边缘：对 www/api/kline Host 回 403 openresty + `X-CCDN-FORBID-CODE: 020100`（该节点未配置这些域名），对 bdis Host 转发到源站后仍被 CW 429；:80 只做 301 → https（via EA-SGP-EDGE7-CACHE1），不落应用。
   ⇒ KB#1013 / KB#1089 的「Host=放行站点 + X-Forwarded-Host=受限站点 绕过来源 ACL」在当前拓扑下**已失效**（放行站点在节点上被 020100 拒、或转发后仍 429）。
2) ws/api/www/m/kline/bdis/obs 当前 CNAME→*.cdnhwc*.com，A 落 87.119.3.35/36/38/39/42/43、129.227.87.49-52、162.128.161.61、23.251.120.80；但这些「华为侧」边缘回包带 `via: EA-SGP-EDGE15-CACHE18`、`X-CCDN-REQ-ID-46B1`，实为 CCDN 边缘转源站 HWWAF。
3) 对 ws.aivora.com 的 :443 与 :80（--resolve 到 87.119.3.39）均回 **429/89B**，Server: CW，Set-Cookie HWWAFSESID/HWWAFSESTIME，Block-Event-Id 31-clou-<n>-<ts>，body {"event_id":...,"error_msg":"Access denied."}；换 Referer/Origin/Accept/X-Forwarded-For/X-Real-IP 无任何变化（31-clou-133/115/12 等不同规则号），说明对 UA/Referer/XFF 不敏感。
4) 104.166.162.42（历史 h3 端点）当前全端口无 TCP 响应；6 条国内 socks5 到边缘 :443 全 L4 超时，:80 被代理自身落地页（CJServer/1.1 + title H0m3l4b1t: YES）冒充；r.jina.ai/otx/crt.sh 在执行机不可达；无可用 VPS。
【判据】只有出现业务 JSON / Spring 404 / nginx 差异 / 301 才算落应用层；429+Server: CW 与 403+020100 都不算。
【回检条件】出现中国大陆出口/VPS、CCDN 节点新配置、或 DNS 换成非 CCDN 边缘。