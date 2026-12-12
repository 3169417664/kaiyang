# 环境分界（两条环境严格分开，不得混用）

## 开发环境 161.33.169.155:3000（X-Powered-By: Express）
- 纯静态前端 + Express 静态服务，/api/* 全部 Express 404 "Cannot GET/POST"（API 路由未部署）
- CORS 全开：Access-Control-Allow-Origin: *，Allow-Methods GET/POST/PUT/DELETE
- Last-Modified 2026-10-20（dev_prod 代码分叉 ~3 周）
- /js/api.js(102KB)：本地沙箱引擎 + 种子凭据（详见条目 momopay-开发环境-js-api.js-明文内嵌三个种子账号凭据-含-admin id=1660）
- 存证：/opt/artex/data/tasks/13/i12257/{raw.txt,confirm.txt}（404 证据）、i12263/login_CN37039.txt（POST /api/auth/login 404 存证）、i12258/dev_api.js、i12258/{dev_login,dev_api,dev_app}_headers.txt

## 生产环境 dealer.momopay.net（源站 172.252.225.41 / 172.252.225.28 同集群）
- React 构建产物（/web-assets/index-BzJVNZ2F.js ~1MB，build-id 2026-11-10），未知路由回退 SPA（200 text/html 8360B ETag "6af2f85c-20a8" Server: cdn，非 API JSON）
- TLS：Let's Encrypt CN=dealer.momopay.net（2026-11-02~2027-01-31）；DNS 链 dealer.momopay.net → CNAME fyae4k7t.pretell.ywgmwh.com → nch8rvym.ywgmwh.com → A 172.252.225.28（DoH 实测；本地 DNS 被 fake-ip 接管须走 DoH）
- 登录入口：POST /dealer/auth/login {dealerCode, secret, totp}；前置 web-gate（/dealer/public/web-gate/status|verify，头 X-Dealer-Web-Gate-Token）；token 响应 accessToken/refreshToken/expiresIn 900s
- 存证：/opt/artex/data/tasks/13/i12259/{origin_headers,origin_body,cf_headers,cf_body}.txt、i12258/{prod_headers.txt,prod_login.html,prodjs/}

# 当前完成/未完成边界（不把未成功项写成已突破）
已验证（零写操作 / 仅授权的 /api/auth/login 一次 POST）：
- dev API 404（两次独立复测）
- 生产 Host 白名单与 CDN 行为
- 生产/dev 认证结构（全部为前端静态分析 + GET 验证）
未成功项（真实卡点）：
- 生产 /dealer/auth/login 从未 POST：无有效 dealerCode/secret 对（dev 种子凭据属于开发沙箱，生产账号体系未验证）
- 生产 TOTP（totpRequired 二段）与 web-gate 前置未测（需 POST 授权 + X-Dealer-Web-Gate-Token）
- 无任何已登记会话 / 商户通道清单 / 资金链路数据：全链 0 落地
- dev 种子凭据在生产的有效性未测（CN37039/ADMIN001 均未在生产尝试）