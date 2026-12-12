## 判定
该 Basic 认证面对弱口令/默认口令维度判否。仅在出现新凭据来源（配置/日志/JS/APK/第三方泄露）或 Spring Security 配置变更（realm 变化、写路径改鉴权）时重开。

## 安全 oracle（零写副作用，可复用）
- 匿名 GET 被保护端点（如 https://capi.coinglass.com/api/strapi/wiki_search?search=x）= 200
- 同一 GET 带 `Authorization: Basic <任意错误凭据>` = 401 + `WWW-Authenticate: Basic realm="Realm"`
- POST 任意 /api/strapi/* 或 /api/articles/<不存在子路径>（不带凭据）= 401（规则按 /api/** 前缀+方法，不按路由）
=> 把「带 Basic 的 GET 是否为 401」当作凭据判定，验证过程不会触发任何业务写入。

## 限速探测
同一错误口令重复 30 次：30/30 401，延迟中位 0.49s（0.46–1.54s），无 429/403、无递增延迟。

## 批次结果
| 批次 | 请求 | 结果 |
|---|---|---|
| capi POST /api/strapi/wiki_search | 1250 | 1250×401，med 0.51s |
| strapi POST /api/articles/zzz-<rand> | 250 | 250×401，med 0.53s |
| GET oracle 复核最可能组 | 250 | 250×401 |
| 定向主机名/年份变体 | 22 | 22×401 |

## 口令面
通用 top ~110（rockyou 经典）、top_100.txt 165 条中文常见、CoinGlass/cg/strapi/capi/cms/coin/crypto + 2022-2026 年份变体；用户名：admin/coinglass/cg/strapi/capi/cms/content/editor/user/api/root/writer/author/administrator/coinglassadmin/coin/test/guest/demo。

## 附带观察
1) 该认证面在 1,772 次请求下无速率限制/封禁；
2) 匿名 GET 若携带任意 Authorization 头即返回 401（不带则 200）；
3) POST /api/articles/<不存在子路径> 返回 401 而非 404，无路由存在性泄露。