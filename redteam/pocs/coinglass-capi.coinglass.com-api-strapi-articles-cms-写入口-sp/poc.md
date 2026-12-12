# 阴性矩阵（2026-11-18，task13）

## 存活 GET（permitAll，带 encryption:true + cache-ts-v2 毫秒；--noproxy '*'）
- /api/strapi/home_list_v2?locale=en → 200|41938
- /api/strapi/wiki_search?keyword=btc → 200|43010
- /api/strapi/pages → 200|197433（62 页，含原始 HTML content）
- /api/articles → 200|92923（Strapi v4 {data:[{id,attributes}]}）
- /api/strapi/page、/api/strapi/wiki_category_list → 200 但应用级 {"msg":"unknown error","code":500}
- /api/price、/api/sys/goto、/api/sys/api/config、/api/fundingRate/list、/api/etf/overview、/api/marketCapRank → 200

## 写方法（POST/PUT/PATCH/DELETE）
全部 401、content-length:0、`www-authenticate: Basic realm="Realm"`、`set-cookie: JSESSIONID=…;Path=/api;HttpOnly`，Spring Security 默认头（nosniff / x-xss-protection:0 / cache-control:no-store / x-frame-options:DENY）。同 host 未知路径 Spring JSON 404、非白名单 /api/strapi/* nginx 502 → 证明非统一拦截层。

## 凭据强度验证（200 次，≥1.5s/次）
用户：admin/coinglass/cg/cms/strapi/root/dev/ops/api/user
口令：Coinglass@2024、Cg@123456、Coinglass@2025、Coinglass@123、coinglass、coinglass123、Coinglass123、strapi2024、Strapi2024、strapi、strapi123、admin、admin123、Admin@123、123456、12345678、password、P@ssw0rd、cg123456、changeme
结果：200/200 401，无 429/封禁/锁定；admin vs 随机用户名无时序差（0.24~0.34s）。自控 C 端账号 email/uid/本地名 及 at/obe token 作 Basic → 全 401（Basic 用户表 ≠ C 端用户表）。

## 绕过差分
- GET+体 → CloudFront 403|915B（GET 带体被边缘拒）；GET 无体 + X-HTTP-Method-Override → 仍 200 读、override 被忽略
- POST?_method=PUT → 401
- PUT 到 /api/articlesX、/api/articles/1/x、/api//articles、//api/articles、尾斜杠、;.css、;matrix、;%2e%63%73%73 → 401
- /api/strapi/pages%2f → Tomcat 400；/api/strapi/pages%00 → CF 400；/api/strapi;/pages → nginx 502
- 大小写 /api/Strapi|STRAPI|Articles → Spring 404（安全规则不匹配但 MVC 也不识别）
- 绝对 URI 请求行 PUT → 401；XFF/X-Real-IP/XFH/X-Original-URL/X-Rewrite-URL/X-Forwarded-Method → 401
- Basic 空口令、":"、非 base64、admin' or '1'='1、admin'-- → 401

## 跨 vhost/host
- fapi.coinglass.com POST /api/strapi/pages → 401 同一 realm（同一 Spring 应用）
- open-api-v4 → 404 {"code":"404","msg":"Endpoint not found…"}；open-api-v3 全 500；open-api nginx 500
- strapi.coinglass.com：/、/admin、/admin/init、/_health、/api/pages、/api/upload/files、/api/users-permissions/*、/api/auth/local、/api/i18n/locales、/api/strapi/* → 502；仅 /api/articles → 200|92923 与 /api/articles/{id} → 200 存活，且与 capi 同路径 sha256 完全相同（同一 Spring 包装）；该 host 写方法同样 401

## 附带观察
GET /api/articles/{id} 命中带调试串 {"msg":"updatePv失败----------------","code":500} 的写逻辑；合法 id 1039034 连续 GET 两次 pv 恒 3（无可观测写入）；id 带引号/空格/AND 1=1/AND 1=2/sleep(3) 全部同一 unknown error 且无时间差 → 数字解析，非 SQLi。