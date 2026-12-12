## 结论（2026-11-14 实测，47 请求）
Fastly「按 URL 缓存、cache key 缺 Authorization → 跨用户私有 GET 串读」假设在 api.thrill1111.com 证否：
- 8 个 URL × {A Bearer 预热 / 无 cookie 匿名 / B Bearer / 匿名二发 / A 二发} + 6 次匿名轮询 + ?_cb 变体反向投毒对照，**x-cache 全部 MISS、x-cache-hits 全部 0**（同 Bearer 同 URL 连发二发也 MISS）→ Fastly 当前对该 API 家族完全不缓存，无串读载体。
- 三态数据归属全部正确：kyc/levels A=Arte/Probe KYC、B=level1:null、匿名=403 token_not_found_in_request；wallets/rakebacks 各自 per-wallet publicId；referrals 双方 {"items":[]}；bonuses/schedule 全局同 md5。
- 反向缓存投毒阴性：匿名预热 _cb URL 后 A 读到自己的新鲜数据。

## 真因：token cookie 认证通道（伪匿名陷阱）
全新 Session 仅带 `Cookie: token=<JWT>`（无 Authorization 头）GET /v1/wallets?fiatCurrency=USD → 200 完整 26 币种钱包列表。API 在 Authorization 缺席时回退读 token cookie（登录 Set-Cookie 30 天）。先前轮次所谓「匿名 200」= 复用了已登录会话/cookie jar（token cookie 残留），换全新会话即 403。缓存机制全程无关。

## 方法论
1. 声称「匿名」请求前必须显式置空 Cookie 头（`Cookie: ""` 或全新无 jar 会话），否则 cookie 通道会让认证响应伪装成匿名可达。
2. 判缓存串读先看 x-cache 是否出过 HIT：全程 MISS 说明目标根本没缓存，不必再磨 vary/Authorization 组合。
3. 该 API 响应无 Cache-Control、vary=Accept-Encoding, Origin（无 Authorization）——当前靠 vcl 不缓存兜底；若站方未来给 API 路由开默认 TTL，此 vary 配置即刻变跨用户串读温床（低危加固观察项，非现存漏洞）。
4. 路径勘误：referral/bonus 自有数据真实端点是 /referral/v1/players/self/accounts/referrals、/reward/v1/players/self/bonuses/schedule、/reward/v1/players/self/accounts/rakebacks（/referral/v1/referral-accounts、/schedules 等短形 404 不存在）。

## 证伪条件
若后续任一带认证 GET 出现 x-cache=HIT，或无任何 cookie/Authorization 的请求返回含他人 publicId/KYC 字段的 200，本证否作废。