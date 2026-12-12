## 适用条件
- 目标官方子域绑定 Firebase Dynamic Links 自定义域（常见于 App 分享/邀请链接）。
- 该域或同项目 Hosting 保留路径 /__/firebase/init.json 匿名可读，且 key 未做 referrer/API 限制。

## 实测要点（inv-labs.brubank.com / android-desa）
- init.json 278B：apiKey、authDomain、databaseURL、messagingSenderId、projectId、storageBucket 全暴露。
- shortLinks 匿名 200，suffix UNGUESSABLE 生成 8 位码；创建后数十秒内解析可能 404，之后生效。
- 预览页对 st/sd 做 HTML 实体转义（&quot;&gt;），XSS 不成立；title/og:title/og:description/og:image 正常回显攻击者值。
- 白名单只允许 www.<domain>/*：userinfo（@）、点前缀、%2540 双编码、// 均 400；afl/ofl/ifl 返回 UNRECOGNIZED_PARAM warning 且被忽略，解析一律走 link。
- 同项目数据面判据：Firestore=403 SERVICE_DISABLED；RTDB=401 Permission denied；Storage=404 bucket does not exist；email/password signup=400 OPERATION_NOT_ALLOWED；匿名=400 ADMIN_ONLY_OPERATION；createAuthUri/sendOobCode 仅给 registered=false / EMAIL_NOT_FOUND（邮箱存在性 oracle）。
- assetlinks.json 常泄露 dev/QA 包名与共享签名证书（信息泄露，非权限）。

## 局限
仅形成官方域钓鱼卡片/品牌滥用投递原语；要升级为开放重定向需 link 白名单内目标本身存在跳转，要升级为 XSS 需预览页未转义。数据/权限面按上表逐项实测即可快速收口。