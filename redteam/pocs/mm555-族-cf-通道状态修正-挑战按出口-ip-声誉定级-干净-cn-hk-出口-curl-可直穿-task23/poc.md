# mm555 族 CF/geo 通道状态（2026-11-14 晚，i2903 实测修正）

## 1. CF challenge 按出口 IP 声誉定级，非纯 TLS 指纹——curl 未被「全形态证死」
kb 7222（18:41）「curl 一切形态被 CF TLS 指纹挑战」是当时已知出口声誉烧穿后的局部结论。
本轮从新筛干净 CN/HK 出口，curl（Chrome/131 UA）直接穿 CF 拿真实 200/7974B「用户登录」业务页：
- http://34.96.238.40:8080 (HK) 200/7974B/1.07s
- http://139.198.113.42:10023 (HK) 200/7974B/9.4s（可复活型：死↔活多次往返）
判据不变（oracle）：clean=200/7974B 含「用户登录」/ cf_challenge=403+cf-mitigated / geo=11564-11567B「暂时不能在您所在的地区提供服务」/ blacklist=11607-11610B「多次登录失败…已被限制」。
证伪条件：新 clean 出口对 curl 也开始返回 cf-mitigated: challenge，则本条失效。

## 2. 源站 geo 允许区比既往认知更窄
geo 页命中：SG（4.144.146.21:80、8.219.97.248:80）、CN socks5（222.71.205.37:1083）——geo 按对端 IP 判定、部分 CN/IDC 也被封；HK 出口多轮稳定放行。「geo 只封 US」不成立。
黑名单页大量命中免费 HK/CN 代理（池 IP 被其他用户失败登录拉黑，20-30min 过期）。

## 3. 浏览器通道对廉价 CONNECT 代理脆弱
playwright headed(xvfb)+stealth（cf_solve_proxy.py 同款）经上述 curl-clean 出口导航全部失败：
ERR_CONNECTION_RESET / ERR_PROXY_CONNECTION_FAILED / ERR_TIMED_OUT（curl 同出口秒级 200）；
VN 出口 42.114.236.34:3128 浏览器 403「请稍候…」挑战 45s 不自解（需 turnstile 点击求解）。
结论：廉价代理杀浏览器多连接/keep-alive；curl 单连接更可靠；浏览器通道仅在代理质量好时用。

## 4. 免费代理寿命分钟级——筛选与使用必须同进程流水线
两次「先筛后用」全死于窗口期（13 发探测全 000）。可复用流水线：/opt/artex/data/tasks/23/i2903/combo_fast.py
（抓 geonode+monosans CN/HK 新鲜候选→并行筛选→clean 即刻同代理跑 13 项未认证探测，每发新建 session×3 重试）。
已知废弃路线：ip-api batch 经平台代理返回非 JSON；proxifly(jsdelivr/raw) JSONDecodeError；hideip.me raw 间歇 ProxyError。
有国别可靠源=geonode+monosans（每轮约 200-300 候选，clean 命中率 <2%）。