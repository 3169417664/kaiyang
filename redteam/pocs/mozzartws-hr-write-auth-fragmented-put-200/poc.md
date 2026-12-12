目标：https://api.germaniasport.hr（HR 租户 MozzartWS，源站 91.213.84.21:443）

一、写面鉴权是逐资源配置，不是按方法整体缺失
匿名 PUT（合法 body '{}'，application/json），间隔 ≥3s：
- PUT /MozzartWS/external.json/bonus-info            → 200 / 2B  "OK"    (updatePlayerBonusInfo)
- PUT /MozzartWS/external.json/freebet-bonus-info    → 200 / 4B  "true"  (updateFreeBetBonusInfo)
- PUT /MozzartWS/external.json/latest-lotto-jackpot-info → 200 / 4B "true" (insertLatestLottoJackpotInfo)
- PUT /MozzartWS/external.json/all-bonus-info        → 500 / 27B 通用
- PUT /MozzartWS/external.json/user-defined-session  → 500 / 84B "Greska prilikom azuriranja korisnicki definisane sesije!"
- PUT /MozzartWS/external.json/reality-check-flag    → 500 / 73B "Prosledjen null za realityCheck pri setovanju"
- PUT /MozzartWS/target-group                        → 500 / 87B "Greska prilikom dodele target grupa clanovima(LCmember-ima)"
- PUT /MozzartWS/external.json/favourite-competitions-for-user → 401 "401: Unauthorized access!"
- PUT /MozzartWS/external.json/favourite-lotto-games-for-user  → 401
- PUT /MozzartWS/external.json/opera-mini-theme-for-user       → 401
即 10 个 PUT 里 3 个匿名 200 成功、4 个进写逻辑、3 个被拦。

二、POST 侧分化
401/25B Jersey 门：webuser-balance、bonus-info、freebet-bonus-info、all-bonus-info、upload-image、accountbalance/withdrawal、deposit-limit-history、dashboard/data、is-user-verified
401/720B Tomcat 容器门（HTML）：/MozzartWS/hdapp/*（change-webuser-status、edit-email）
200 匿名：session-create（{}→169B status=FAILED）、find-web-user-data（{}→104B "Prosledjeni kriterijum za web korisnika ne postoji"）
500 通用（穿层）：casino-deposit、news/save、changepassword、register-v2
403/59B "Trenutno nije moguce koristiti na produkcionim okruzenjima!"：login、userinfo（生产禁用守卫）

三、方法学陷阱（务必记住）
畸形 JSON 体（单个 '{'）会在鉴权过滤器之前抛 500/27B：
  POST /external.json/bonus-info '{}' → 401 ；同一资源 '{' → 500
因此「畸形体返回 500」不能证明穿过鉴权；做方法感知差分必须用合法 body（'{}' 或 schema 合法空对象）。同理 text/plain + '{}' 也只是消息体读取器失败，不构成绕过证据。

四、运维类资源只做 OPTIONS
reloadcache/rounds/put、session/toggle-*、session/change-omega-cb-config(-on-all-servers)、maintenance/set-message、dashboard/invalidate-money-cache 均返回 Allow: POST,OPTIONS；DELETE /lotto/gamesNotToBeLoaded → Allow: HEAD,DELETE,POST,GET,OPTIONS（未发任何载荷）。

五、公网可达
经 Cloudflare OPTIONS https://api.germaniasport.hr/MozzartWS/external.json/bonus-info → 200 + allow: POST,OPTIONS,PUT。