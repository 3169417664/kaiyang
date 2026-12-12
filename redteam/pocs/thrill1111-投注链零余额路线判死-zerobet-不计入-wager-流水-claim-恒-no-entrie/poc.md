# thrill1111 投注链零余额路线判死（i2821，2026-11-14，全阴性收口）

## 1. zeroBet 不计入 wager 流水（主探针，决定性阴性）
老号 probesr7uahzk（play_casino）按 KB #7175 配方连打 zeroBet：5/6 发 200 正常落单（1 发因我方乘数精度 0.02 被 IntegrityCheckFailed 拒——cov 0-49.5 合法乘数表示仍未破，0.99/49.51=0.0199959…不被接受），active seed nonce 7→13（+6，含被拒单烧 nonce 一致 #7178 怪癖）。
落单后三读面全部无动：
- GET /reward/v1/players/self/accounts/rakebacks?fiatCurrency=USD → items 全 0（紧接 + ~10min 延迟复测两轮一致）
- POST .../rakebacks/claim → 400 {"errorCode":"invalid_transaction","message":"Transaction doesn't have any entries"}（基线/落单后/延迟复测恒定）
- GET /player-game-activity/v1/player/profile → stats.betsCount=0、allTops/casinoTops/sportsTops 全空（5 发落单也不建 profile 统计）
- GET /v1/wallets 25 币种全程 0E-18
XP/等级进度无独立读端点（chunk 仅前端 xp-wager-calculator 客户端算）——wager 记账唯一门面=claim entries，恒空。
**结论：零余额→zeroBet→rakeback/活动门槛 的零成本领钱路线整体判死。** wager 记账只在真实资金变动时产生（zeroBet=纯结算游戏，无 wager 计量副作用）。

## 2. scheduled 多人房未部署（KB #7178 §6 挂起线索关闭）
- POST /v2/games/original/launch {"gameKey":"thrill-crash"} → 200 sessionId（launch 口对未上线游戏也发 sessionId）
- originals-scheduled-api.thrill-games.com：GET /health → 200 "Healthy"（应用活着）；/v1/dice/init（对照，该引擎确定存在）、/v1/crash/init、/v1/slide/init、/v1/roulette/init（全部带合法 warmup cookie+会话+头三件套）→ **一律 404 空体**。同会话同头打 originals-instant-api /v1/dice/init → 200。
- 主站 chunk 目录代码：COMING_SOON_GAMES=[thrill-hilo, thrill-crash]——crash/hilo 在本镜像属 coming-soon，scheduled 房未开。
- seed 链引擎无关：crash 会话与 dice 会话打 games-utils seed/activeandnext 返回同一 active seed（同 id 96831d53/serverSeedHash/clientSeed/nonce=13）；crash 会话 seed/history 同样仅退役后揭示（seed2 DsooFKHE…）。scheduledSeedData 面不可达 → 「scheduled 房揭示 seed 反推 instant 注单」线在本镜像不存在攻击面。
**证伪条件：① scheduled-api /v1/{product}/init 任一产品返回 200（房上线）→ 重开 §6 时序探针；② 目录把 crash/hilo 移出 COMING_SOON → 重查；③ 任一端点对 active seed 返回非空 serverSeed 或 scheduled 轮次揭示明文 seed → 立即升级。**

## 3. 新判别式：thrill-games.com 主机必须带 thrill-visitor-id（伪 404 陷阱）
originals-instant-api / originals-scheduled-api / games-utils-api 全部在 Cloudflare 后，**必须先 GET https://thrill1111.com/ 拿 thrill-visitor-id cookie**（curl_cffi chrome131 同会话）。无该 cookie → 所有请求（含确定存在的 /v1/dice/init）→ **404 空体 server: cloudflare**，与「路由不存在」同形——曾致一轮 5 探针假阴性。判别：空体 404+server:cloudflare=边缘拒；JSON 404（如 X-PRODUCT-NAME 短名→"The requested game configuration was not found."）=服务级游戏不存在；JSON 400 IntegrityCheckFailed=头三件套缺/错。
三主机共用边缘 172.66.40.149/172.66.43.107（anycast）。

## 4. 边界与 OPSEC
全程自有老号、低频≥3.4s、目标请求 ~54 发（≤60 限额）；响应原文落 /opt/artex/data/tasks/21/i2821/{phase1_baseline,phase2_zerobet,phase3_scheduled,phase3b_shape,phase3d_sched_warm,phase3e_discrim,phase4_delayed_recheck}.jsonl。未发现可报 finding 的缺陷，无资金移动，无提现发出（无正余额可提）。