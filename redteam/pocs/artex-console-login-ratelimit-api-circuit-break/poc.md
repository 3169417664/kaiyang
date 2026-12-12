## 目标本质
ym.qeeeu.cn（解析链 wjkm93e5.vip.gaofang.host → cnddos.gaofang.host → 127.0.0.1，高防 CNAME 断裂）不是业务站点本体，而是部署在源站 124.222.52.161 上的一个「ARTEX 自主安全验证控制台」实例。真实业务站点是同 IP 的 www.qeeeu.cn（LyLme Spage v2.7.0 导航页，另案处理）。对 ym.qeeeu.cn 做权限/数据库/源码类目标的预期收益为零，打实体应转向同 IP 的 www 站与 3306/8888 等服务面。

## 前置条件
- 能直连 124.222.52.161:80（本机有代理时必须加 --noproxy '*'，否则代理页污染判据）。
- HTTPS 不可用：TLS 握手 unexpected eof，只能走 HTTP。

## 复现步骤
1) DNS 链断裂判定：`dig +short ym.qeeeu.cn A` → CNAME 到高防节点，最终解析出 127.0.0.1，说明高防回源配置异常；`curl -v https://ym.qeeeu.cn/` TLS 握手失败。
2) HTTP 兜底页指纹：`curl -s --noproxy '*' http://ym.qeeeu.cn/` → 200, Server: nginx/1.18.0 (Ubuntu), ~12514B, `<title>ARTEX — 自主安全验证控制台</title>`。且任意路径（/login、/admin、/.git/HEAD、/.env、/www.zip、/robots.txt）全部返回同一个 200/12514 页面（Next.js __next_error__ 兜底）——大面积极为一致的 200 页面是 Next.js 前端兜底的判据，不是目录遍历命中。
3) 唯一真实后端枚举：
   - `GET /api/health` → `{"ok":true,"service":"artex","version":"0.4.5"}`
   - `GET /api/auth/status` → `{"guest_enabled":false,"guest_username":"guest","initialized":true}`
   - `POST /api/auth/login {"username":"admin","password":"x"}` → 401 `{"error":"用户名或密码错误"}`；连打约 6 次后 429 `{"error":"尝试次数过多，请 N 秒后再试"}`（约 30 秒窗口，超阈值后升级到约 295 秒）；username=guest → 403 游客未开启，无用户名枚举差分。
   - 其余 /api/* 一律 401，无 OpenAPI/swagger。
4) 限流触发熔断（自保护）：连续 6+ 次登录失败后，整个 /api 后端返回 502 Bad Gateway，60-90 秒后变为 nginx 404 Not Found，连原本正常的 /api/health 也 404，约 25 分钟未恢复。控制台静态页一直 200。这是运维熔断/保护性下线，不是可利用漏洞。
5) 源站端口面（124.222.52.161）：22 (OpenSSH_9.3) / 80 / 443 / 888 (宝塔面板口, 403) / 8888 (nginx 404) / 3306 (MySQL 远程被禁："Host '195.72.188.127' is not allowed to connect" —— 腾讯云 MySQL 出网默认白名单)。

## 常见失败原因
- 走系统代理打目标是判据污染的主因，务必 --noproxy。
- HTTPS 打不通不是目标挂了，是高防 CNAME 链配置异常，换 HTTP。
- /api 502/404 期间不是目标被攻破，是登录限流熔断了后端，等 25 分钟以上再验。
- 3306 连不上不是没开，是远程访问被白名单禁了，需要拿到面板/主机权限后本地进。