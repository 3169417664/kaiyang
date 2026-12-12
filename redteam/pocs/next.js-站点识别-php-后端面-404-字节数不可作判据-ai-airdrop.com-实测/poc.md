## 背景
目标 ai-airdrop.com 主域为纯 Next.js 应用（Cloudflare 前置）。任务假设「主域存在 EasyPay 同族 PHP 后端面（/api.php /mapi.php /submit.php /admin/login.php /user/reg.php /config.php）」，实测全部证否。

## 正确判据（关键）
不要用 404 响应体字节数判断 PHP 后端是否存在。Next.js App Router 下不同路由组有独立 layout 的 notFound 边界，404 体积会差 ~10KB：
- 随机路径 /zz-randnotexist-8f3a1c9e → 404 / 26609B
- 随机 /zz-randnotexist.php → 404 / 26604B
- /admin/login.php、/admin/ajax.php、/admin/index.php → 404 / 16516~16517B（**小 10KB，但仍是 Next.js**）

唯一可靠的三条判据：
1. 响应头有无 `x-powered-by: Next.js`
2. 响应头有无 `vary: rsc, next-router-state-tree, next-router-segment-prefetch`
3. 正文是否为 Next.js 整页壳（含 `<title>404: This page could not be found.</title>`）
三者任一命中即为 Next.js 整页 404，不是 PHP 存在信号。

## 真正的「非 Next.js」识别信号（本目标实测）
`/api/pay/ownepay/notify` 返回 400 / 4B / `content-type: text/plain;charset=UTF-8`（**分号后无空格 = PHP/Java 写法**），且**不带** x-powered-by / CSP / vary。
对照 `/api/pay/bepusdt/notify` 返回 200 / 7B `success` / `text/plain; charset=utf-8`（**分号后有空格 = Node 写法**）。
→ Content-Type 的分号空格差异可作为运行时分区分指纹，无需扫目录。

## 方法论
- 先打随机路径 + 随机 .php 路径建立双阴性基线，再打目标路径；按「头指纹 + 正文结构」而非体积比对。
- 路由是否为通配 rewrite：枚举 `/api/pay/{channel}/notify` 多个渠道名，全部 404 整页 → 说明是硬编码路由而非通配。
- 静态文件（/robots.txt、/sitemap.xml）不走 Next.js 渲染，200 且无 x-powered-by，不要误判为「另一个应用」。