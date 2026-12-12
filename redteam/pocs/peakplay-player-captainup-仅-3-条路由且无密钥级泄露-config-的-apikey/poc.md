# api.peakplay.com /player/captainup/* 全测绘（task#36 intent#6405）

## 结论（负向，勿重复投入）
1. 命名空间只有 3 条路由，全部要玩家 Bearer：
   - GET  /player/captainup/config  → 200 {apiKey, clientToken, user:{id,name}}；无 Auth=401
   - POST /player/captainup/session → 200 {player_session_token:"cup_ps_…"(约15min TTL), expires_at, player_id(CaptainUp Mongo ObjectId), player:{app_specific_id=peakplay玩家UUID, name, currencies, badges/quests/streaks/inbox/private_activities…}}，26KB，响应无 email/phone（PII 仅昵称）
   - DELETE /player/captainup/session → 204（之后可重新 mint）
   其余 reward(s)/quest(s)/progress/leaderboard/token/refresh/status/profile/activities/claim/inbox/badges/achievements/tournament/streak、webhook/callback/events/claim(s)、/webhooks|captainup、/player/integration/captainup/* 全 Fastify 404；config 无写方法。
2. **apiKey/clientToken 不是服务端 secret**：SPA bundle 直接 `_CaptainUpWidget.setAuthDetails(a.apiKey,a.clientToken)`，同一对值还在 /player/config/authenticated 的 engagement.captainup 里下发；operator 侧另有 {apiSecret,scionSecret} 且未在玩家面回显。因此不按 Paysafe 生产密钥泄露定级；CORS * 亦为全局行为，无独立危害。
3. debug 开关 captainUpSessionAuthDebugLogging 仅门控浏览器 console.info/warn（只打印 expiresAt/错误对象，不含 token），无服务端 verbose 面。
4. 服务端门控缺失（CWE-602，低影响）：前端 yA 要求 isEmailVerified && isLocationValid 才初始化微件，但实测 isUserVerified=false 且 /player/geolocation/check 返回 401 xpoint geolocation challenge 的玩家仍能 POST session 拿到 200 与第三方 token；影响仅限 CaptainUp 互动平台，未证明可换 SC，余额零变化。
5. IDOR 阴性：POST body 的 playerId/app_specific_id/userId/id 均被忽略（身份只取 Bearer claims），与既有 player API 一致。
6. cup_ps_* 第三方 token 当 Bearer 打 /player/account → 401，不被 peakplay 接受。

## 后续线索（未完成，需评估授权边界）
mint 响应的 private_activities 含 captain_claim（reward_amount=10000，第三方 reward_type），inbox 欢迎消息含 "Get 2SC free coins" 年龄验证引导。若 CaptainUp 奖励经 scionSecret webhook 回写 peakplay 余额，可能存在「互动奖励→SC」链；但 peakplay 侧不存在任何 captainup webhook/回调路由（8 条候选全 404），领取发生在范围外 captainup.com，未触碰。

## 复现（换目标改域名/ALB IP/Site-Domain）
curl -sk --resolve play.peakplay.com:443:44.206.54.23 -A "$UA" -H 'Host: api.peakplay.com' -H 'Site-Domain: play.peakplay.com' -H "Authorization: Bearer $TOK" https://play.peakplay.com/player/captainup/config
curl -sk ... -X POST -H 'Content-Type: application/json' -d '{}' https://play.peakplay.com/player/captainup/session
