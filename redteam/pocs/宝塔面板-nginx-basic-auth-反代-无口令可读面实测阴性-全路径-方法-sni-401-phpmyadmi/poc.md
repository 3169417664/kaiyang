## 探测矩阵（全部实测于 16.162.16.241:15891, HTTPS）
- 路径：/ /login /api/panel/get_status /api/system/status /pma/ /phpmyadmin/ /.well-known/acme-challenge/test /favicon.ico /robots.txt /index.php /bt /config /.user.ini /static/ /api/ → 全部 401:0，Content-Length: 0，Server: nginx（无版本），X-Frame-Options: SAMEORIGIN
- 变形：/LOGIN /./login //login /%2e/login /login/../api /..%2f..%2fetc/passwd → 401
- null-byte 与 absolute-URI（/login%00、GET http://127.0.0.1:8888/ HTTP/1.1 等）→ 仅 nginx 404 静态页 146B（跳过 auth 但到不了后端，无信息量）
- 方法：GET/POST 401；PUT/DELETE/PATCH/HEAD/TRACE/OPTIONS/PROPFIND → 404:0 空体
- SNI（无/localhost/内网主机名/业务域/随机）+ Host（含 127.0.0.1、内网主机名、空 Host）→ 全 401，realm 随 $host 变化（可泄露内网主机名，见另一条弹药）
- 默认口令 10 组（admin:admin/admin:123456/bt:bt/root:root/...）→ 401，无区分
- 版本指纹：401/404 均无 nginx 版本号；仅证书 Issuer O=宝塔面板、RSA4096、10 年有效期可确认是 BT 面板，版本不可得
## 端口面
- naabu -p - 全端口：仅 22(OpenSSH_9.6p1 Ubuntu-3ubuntu13.20)/80/443/15891
- 宝塔默认 888(phpMyAdmin)、8888(面板)、8443、8444、8686、8889 全 closed
- 80 端口 Host:127.0.0.1 → /nginx_status 200（stub_status 可读）；/pma /phpmyadmin 404
## 结论
phpMyAdmin 直连不存在；未授权面板 API 无入口；.well-known 也被 auth 覆盖。若遇到同类目标，优先转「同一 IP 上其他 vhost / 源站直连旁路 / SSH」而非继续在面板端口上试路径。