# crowncoinscasino.com Bingo 赛事 opt-in 时间窗校验缺失（复现手册）

## 前置条件
1. 任一可登录账号的 Firebase ID Token（匿名铸造链可用：真实浏览器 CDP 抓 App Check token →
   POST https://identitytoolkit.googleapis.com/v1/accounts:signUp → /v1/user/login 换 crown 平台 idToken；
   手法详见同库条目 firebase-anonymous-signup-appcheck-only-minting）。
2. 出口必须是美国 IP：Cloudflare 地域墙，非美出口返回 CF 403、body 为单字符 "."。
   每发请求核验响应头 cf-ray 后缀为美国机场码（本轮 -LAX）。
3. 目标赛事处于「已排期但未开始」状态（距 startDate 可达数十小时），upcoming-events 能取到 eventId。

## 复现步骤
① 取尚未开始的场次 eventId（注意路径是 /v1，eventType 必须小写 bingo）：
   GET https://api.crowncoinscasino.com/v1/metagame-events/upcoming-events?eventType=bingo&daysAhead=30
   Authorization: Bearer <idToken>
   Origin: https://crowncoinscasino.com
   → HTTP 200，data.upcomingEvents[] 含 eventId / coinType(GC|CASH) / gameId / startDate / endDate。

② 窗口外 opt-in（本轮距 startDate 约 32 小时，窗口未开启）：
   POST https://api.crowncoinscasino.com/v1/metagame-events/opt-in
   Authorization: Bearer <idToken>
   Content-Type: application/json

   {"coinType":"GC","eventId":"<第①步返回的 eventId>"}
   → HTTP 200 {"data":{"success":true,"message":"Record updated successfully"},"errors":[]}
   CASH/SWEEP 场（coinType:"CASH" + 对应 eventId）同样 200 受理，无 NotStarted/NotOpen 类拒绝。

## 判据（怎么确认是真命中而非无条件成功）
- 阴性对照：eventId 用伪 UUID（如 00000000-0000-4000-8000-000000000000）或空 body {} →
  HTTP 500 {"data":{},"errors":[{"name":"InternalServerError","description":"Internal Server Error","errorCode":3005}]}。
  说明上一步 200+success:true 是真实命中了事件记录，服务端存在 eventId 存在性校验，
  但不存在时间窗/状态校验。
- 阳性/阴性差异即漏洞成立：合法未开始 eventId → 200 success；伪 ID → 500/3005。

## 业务影响限制（复现者注意，影响定级）
后置读回侧本轮未观察到任何可见变化，业务转化未证实，故仅定 low：
- GET /v1/metagame-events → {"metagameEvents":{"userEvents":[],"featureBalances":[]}} 仍为空；
- upcoming-events 事件对象无 isOptedIn 字段；
- 钱包余额零变化（gcCoin 1,400,000 / bsc 65 / cash 0 均未变）。
复现时应在窗口开启后再读回 / 观察是否转化为参赛资格或券，若能转化可升级严重度。

## 失败常见原因
- 非 US 出口：CF 403 body 为单字符 "." → 换 US 出口并核验 cf-ray 后缀。
- eventType 大小写错误（BINGO）或路径写成 /v2 → 空列表或 404；正确为 /v1 + 小写 bingo。
- idToken 失效（Firebase idToken 约 1h 有效期）→ 用 refreshToken 换新。
- eventId 用了前端展示 ID 而非 UUID 主键 → 必须用 upcoming-events 返回的 UUID。

## 本轮证据（2026-11-04T17:39-17:45Z，US socks5 出口，每请求 cf-ray -LAX 校验，账号 userId 9335181 匿名新铸）
- GC 场 eventId=40e531c3-97a7-4adf-ad39-c0c396d3fa24（gameId 28418, CASUAL, 2026-11-06T01:30-01:55Z）
  → 200（cf-ray a5556d597f23a8a6-LAX）{"success":true,"message":"Record updated successfully"}
- CASH 场 eventId=21dd61f3-bfd1-4122-bec4-280f275d1e69（gameId 28433, SWEEP, 02:00-02:30Z）
  → 200（cf-ray a5556d97cdadc65b-LAX）同句
- 对照：伪 eventId / 空 body → 500 errorCode 3005
- 留档：up_bingo_lc.json、optin_optin_gc.json、optin_optin_cash.json、optin_optin_badid.json、optin_optin_empty_GC.json、me_list_after.json