## 打法
U.BET/LuckOne 模板博彩站前端统一走 /backend（apiBase()='/backend'），前端逆向（chunk 检索 apiBase/getToken/localStorage luckone.playerToken）后直接裸测只读面。

## 正面判据（实测有效）
1. 只读 feed 类端点完全无鉴权：裸 GET（无 Authorization、无 X-LuckOne-Audience 头）即 200：/backend/games、/backend/live/snapshot、/backend/live/entries/{id}、/backend/site-settings、/backend/catalog、/backend/promotions、/backend/market/rates、/backend/auth/social/config（泄 Telegram botId）、/backend/health、/backend/api。
2. feed 里的 19 位雪花 bet id 可直接打 /backend/live/entries/{id} 取玩家画像：profile.wagered（累计投注额）/bets/wins/vipName/joinedAt，历史 id 无时间窗口校验。

## 证否情报（别再走）
1. snapshot 分页扩量：limit/cursor/page/pageSize/before/betsLimit/highRollersLimit 全被服务端忽略，bets/highRollers 各固定 18 条，写死。
2. bet id 全库枚举：id 与投注时间无可推导关系（标准 snowflake 移位不匹配、线性差值比互相矛盾），±1 相邻 404 entry_not_found，64-bit 稀疏空间不可爆破；id 唯一来源是 feed 本身。
3. /backend/api 与 /backend/health 仅 {"status":"ok"}，非 OpenAPI/路由列表。
4. realtime-ws：wss://host/realtime-ws 带同源 Origin 头可完成握手但服务端随即 1000 关闭（需订阅协议帧），数据与 snapshot 同源，无额外价值。
5. 该站 /admin 与 /backend/admin/* 为 nginx 404，管理后台不在该域；无 source map、无硬编码密钥、CORS 不反射 Origin。

## 利用上限
纯只读面：无写端点、无凭据泄露、玩家名脱敏（ye***ru 形态）、无完整 PII、数据量级封顶在"36 条 feed + 按 id 画像查询"。维持 low，无权限升级路径；真实价值是运营数据暴露 + 单玩家资金画像按 id 探查。