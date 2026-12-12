## 命名空间地图（源自 api.germaniasport.hr /MozzartWS/application.wadl?detail=true，去 external.json 后 159 条）
- dashboard/* 38（GET 型：get-user-identity、validate-user-for-sms-payment、dashboard-service-read-flag；GET 型 setter：set-dashboard-service-read-flag?flag=）
- session/* 22（读型 GET：omega-cb-config、omega-cb-config-all-servers、session-reporting-status[-all-servers]、server-omega-status、servers-omega-status、uberticket-fetching-state、global-uberticket-fetching-state；写型 GET：enable/disable/toggle*/expire，勿执行）
- reloadcache/* 18（GET 即触发缓存重载；唯一纯读 getRoundsFromCache=/reloadcache/rounds?roundCount=）
- cache-utils/view-cached-data/{cacheKey}（GET 读缓存）
- transactions/{lcMemberId}、transactions/get-by-user?lcMemberId&countryId&date(dd.MM.yyyy)
- info/loadAverage、info/bettingShops、info/cities(POST)
- streaming/{offer,statistics,adminappinfo(GET)}、lotto/{getTicket,getResultsByGame,gamesNotToBeLoaded}、news/*(POST)、webticket/*、accountbalance/*、businessunits/*、internet-payment/*、hdapp/*（Tomcat Basic 401）、target-group(PUT)、maintenance/set-message、email/send、health
- 24+32 个常见/业务命名空间猜测（admin、internal、actuator、config、status、users、payments、amadeus、wallet、bonus、voucher、loyalty、omega 等）全部 404 47B → 上述 WADL 集合即完整命名空间

## 实测匿名结果
1) GET /MozzartWS/session/session-reporting-status-all-servers → 200 ["http://192.168.191.218:8080: \"ON\"", ...6 台]
2) GET /MozzartWS/session/servers-omega-status → 200 内部地址+omega 状态；/global-uberticket-fetching-state 同
3) GET /MozzartWS/session/omega-cb-config-all-servers → 200 6 组 {"timeIntervalInMilliseconds":60000,"failurePerTimeIntervalThreshold":5}
4) GET /MozzartWS/reloadcache/rounds?roundCount=1 → 200 689B，带出 cacheKey：betting_round_cache_key / ROUND_ID_CACHE_KEY-2492 / 2026-11-12-ROUND-
5) GET /MozzartWS/cache-utils/view-cached-data/betting_round_cache_key → 200 117B {"id":2492,...}；随机 key → 204 0B；经 Cloudflare 公网同 200
6) GET /MozzartWS/transactions/get-by-user?lcMemberId=999999999&countryId=1&date=11.11.2026 → 200 {"transactions":[]}（缺 date/格式错 → 500 27B）
7) GET /MozzartWS/streaming/adminappinfo → 200 160KB（1326 条 liveMatches）；/info/loadAverage → {"loadAverage":1.05}；/dashboard/dashboard-service-read-flag → true
8) hdapp/* 全部 401 720B + WWW-Authenticate: Basic realm="Access to the site"（Tomcat 9.0.83，容器级，与 Jersey JWT 层不同门）
9) internet-payment/failure-intesa → 301 Location: https://old.mozzartbet.com/sr/korisnik#payInIntesaFailure（遗留域线索）

## 阴性基线（防假阳性）
- 随机不存在路径 OPTIONS/GET → 404 47B text/plain "404: The requested resource could not be found!"
- application.wadl → 404 83B text/html（容器页，与 Jersey 404 是两层）
- cache-utils 无效 key → 204 0B

## 红线
只做 OPTIONS/GET；session/reloadcache 的 POST/PUT/DELETE 与写型 GET（toggle/enable/disable/expire/refresh/reload*）只取 Allow 观察不执行；不批量枚举真实用户 id/证件号；间隔 ≥3s。