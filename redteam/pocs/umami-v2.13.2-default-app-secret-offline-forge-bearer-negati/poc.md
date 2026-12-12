# Umami v2.13.2 默认 APP_SECRET 离线伪造 Bearer —— 阴性 + 机理修正（对照 v3 弹药）

## 一、先判版本再动手（省 80% 无用功）
1. GET /api/version → 200 {"version":"2.13.2"}。匿名可得，先拿精确版本。
   - v3.x（≥3.0）才走库内「默认 APP_SECRET → sha512 → HS256 JWT → AES-256-GCM → Bearer」弹药（kb 条目 5765）。
   - v2.13.2 的 Bearer 机理不同：载荷是 {authKey}（一个指向 Redis 记录的密钥），用户数据存 Redis，不是 userId JWT。纯离线伪造在本版本天然受限，即使拿到 APP_SECRET 也需服务端 authKey。
2. 判据：v2.x 就直接转「会话通道重放/Redis 侧信道」路线，别再硬做离线 JWT。

## 二、通路前置（必读）
- 该域按出口地域放行：本机直连或记录代理 → curl 35 TLS EOF 或 403(552B, openresty)。
- 必须走境外(TW)出口网关，cf-ray=TPE 才正常服务。基线：无认证头 GET /api/me → 401 16B。

## 三、取真实 token oracle + 反验密钥
1. POST /api/send（零凭据、本身就是匿名写原语）：
   {"type":"event","payload":{"website":"32ff3f64-5b1b-4ccd-aa60-2ae67f5e42ee","hostname":"166dh2.com","url":"/","referrer":""}}
   → 200 返回 579B HS256 JWT（payload={id,websiteId,hostname,browser,os,country:"TW",visitId,iat}）。
2. 对该真实 token 做离线验签：40+ 密钥派生组合（默认 APP_SECRET "replace-me-with-a-random-string" 的 sha512/hmac/原始/utf8/hex 等变体）→ 全部验不出 → 该实例 APP_SECRET 已被改过。
3. 判据：能对真实 token 验出签名 = APP_SECRET 可恢复；全部失败 = 离线伪造路线关闭。

## 四、伪造全 401（证伪记录）
- Bearer <HS256(默认派生 key, {userId:<随机uuid>,role:admin})> → /api/me 401
- Cookie: umami.auth=<同 token> → 401
- alg=none 三种写法 → 401
- /share/32ff3f64-... 公开页 self.__next_f 数据仅含 shareId，无 userId/username → 公开面拿不到伪造前提。

## 五、失败常见原因
1. 出口不对（非 TW）→ TLS EOF/403，先把通路修好再谈认证。
2. 版本没先看 → v2 用 v3 弹药必然 401。
3. APP_SECRET 已改 → 任何默认派生都白搭。
4. 证伪条件：日后取得 APP_SECRET 且能签出 /api/me 接受(200+user)的 Bearer，则「APP_SECRET 已被改过」为错。

产物参考：/opt/artex/data/tasks/23/i3207/（act_token.txt 真实token、v2probe.log、sharepage.js、auth.ts、crypto.ts 源码取证）。