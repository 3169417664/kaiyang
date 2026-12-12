基线：curl -sk --resolve api.momopay.net:443:172.252.225.41 https://api.momopay.net/metrics → 403 28B "code=403, message=forbidden"（text/plain，带 Traceparent 头，源站直出）。

已证否的绕过轴（全部恒定 403 28B，与基线逐字节一致）：
1. 伪造源 IP 头 16 组：X-Forwarded-For(127.0.0.1/10.0.0.1/192.168.1.1/172.17.0.1/多值链)、X-Real-IP、X-Forwarded-Host、X-Origin-IP、CF-Connecting-IP、True-Client-IP、Forwarded: for=127.0.0.1，及全组合。gin 后端不信任任何转发头。
2. 路径/形态：/metrics/、//metrics、/metrics?x=1、/./metrics、/%6Detrics 均 403；/Metrics、/api/metrics、/dealer|admin|cashier/metrics 真实 404(19B)；HEAD→405 证实路由真实注册。
3. vhost：admin/cashier/dealer.momopay.net 的 /metrics 200 是 SPA catch-all（随机路径同长度 index.html），非后端；Host: localhost → nginx 530。
4. 伪 token：Bearer fake/空、Basic base64、X-Metrics-Token 等全 403。

判定：应用层源 IP allowlist（公网全拒），头注入不可绕。别再对同类 Go/gin + Cloudflare 生产站点重复此矩阵。