# thrill1111.com originals 投注钥匙与下注契约（i2781 实弹，2026-11-14；#5790 续篇）

## 0. 一句话
X-PLAYER-TOKEN = POST /v2/games/original/launch 返回的 sessionId（UUID），带它即可打 games-utils-api fairness 全端点；下注传输 = originals-{instant|scheduled}-api.thrill-games.com/v1/{gameProduct}/bet，body 由 prepareBetPayload 展开（含原生 zeroBet 概念）。

## 1. 钥匙破解（三步全 200 实证）
1. POST https://api.thrill1111.com/v2/games/original/launch —— body 必须扁平（Controller=io.paradym.game.api.OriginalGameController.launchOriginalGame(LaunchOriginalGameRequest,String,String)，不嵌 payload 包装；4 字段全 NotNull：gameKey/underlyingCurrency/visibleCurrency/platform，isDemoMode 可选）：
   {"gameKey":"thrill-dice","underlyingCurrency":"BTC","visibleCurrency":"USD","isDemoMode":false,"platform":"desktop"}
   → 200 {"sessionId":"01a1da7a-3643-7617-b1c5-b53af9ea9017"}
   gameKey 真实形态 = `thrill-<engine>`：thrill-dice/thrill-crash/thrill-limbo/thrill-roulette/thrill-hilo/thrill-slide/thrill-glass-bridge/thrill-crash-witching-heights/thrill-slide-vip（主站 chunk 字面 + 全部实弹验证 thrill-dice/crash/limbo 200）；裸引擎名 "dice" → 404 game_not_found。
2. GET https://games-utils-api.thrill-games.com/v1/seed/activeandnext 头 X-PLAYER-TOKEN: <sessionId> → 200 {"data":[activeSeed,nextSeed]}（active: id/serverSeed=""/serverSeedHash/clientSeed=mLinnUo57mwCP6QY/nonce=0/isActive=true; next: id/serverSeedHash=533DB660...）。
3. 头三件套（SDK CxPhn7Xa.js 字面）：X-PLAYER-TOKEN=session.token、X-PRODUCT-NAME=gameName（如 dice）、X-BROWSER-SESSION=浏览器会话 id；prefixUrl=`${gameType==="scheduled"?originals-scheduled:originals-instant}-api.thrill-games.com/v1/${gameProduct}/`。

## 2. 错误分型（X-PLAYER-TOKEN 验证 oracle）
- 无头/错头形态 → 400 {"responseCode":"IntegrityCheckFailed","message":"...Player token is missing."}
- 平台 Stytch JWT 作 X-PLAYER-TOKEN → 500 IntegrationError（= i2765 上轮卡点真相：缺 sessionId 钥匙，非被墙）
- sessionId 作 Authorization: Bearer → 同 400 IntegrityCheckFailed（只认 X-PLAYER-TOKEN 头）
- demo 会话 sessionId 与 real 返回同一账号级 seed 对 → seed 链挂账号不挂会话，demo 探路即读 real 的 seed 状态

## 3. dice 下注契约（D_Q4Gz5h.js+CxPhn7Xa.js 字面还原，未实弹）
POST /v1/dice/bet，json body = prepareBetPayload 展开：
{walletCurrencyIsoCode, anchorCurrencyIsoCode, anchorToWalletExchangeRate, inputInAnchorCurrency,
 walletNetStakeAmount(=inputInAnchorCurrency?stake*rate:stake), anchorNetStakeAmount(=反向),
 coverage:[{fromValue,toValue}]（Under:[0,minValue-step] / Over:[maxValue+step,100] / Between:[from,to] / Outside:两段）,
 payoutMultiplier, gameMode:"Under"|"Over"|"Between"|"Outside", autoPlaySessionId, playoutTimeMilliseconds}
响应 data 字段：balanceAfterBet / balanceAfterWin / wonMultiplier / wonWalletGrossAmount / wonAnchorGrossAmount / result / roundId；客户端原生 zeroBet（zeroBet: stake===0 的历史记录标记）——零额下注请求在客户端就是合法形态，①三态判据可直接实弹。
其他同源端点：GET init?<query>（gameSettings/currentRound/汇率）、post seed/rotate {newClientSeed}(16字符)、get seed/history、get seed/{id}、post provablyfair/replay/{gameProduct}、GET round-seed/p/{roundId}（免 token 公共变体）。

## 4. 账号权限差分（新卡点）
- 新注册号（gtx2778ofpahyjq@mail.net，钱包全 0E-18）打 launch → 403 permission_denied "Subject player:<publicId> lacks permission 'play_casino' on player_organisation:paradym"
- 匿名 → 403 token_not_found_in_request
- 老号 probesr7uahzk@mail.net（credential_id=42）有 play_casino，全部 200
→ launch/fairness/bet 面实测一律用老号或先解决新号 play_casino 授予面（权限来源未定位，交规划者）。

## 5. 下一步（i2781 剩余）
① zero-bet/微额 bet 实弹三态判据（契约已全还原只差发射）；② 金额弱校验矩阵（负数/0/1e18/decimals 错配，同 #2738 提现面弱形态）；③ rotate 后 next.serverSeedHash + round-seed/p/ 公开旧 serverSeed → 预推必胜（双账号对照）；④ sessionId 作频道键走 #2703/#2704 Centrifuge ws1-4 订阅游戏频道抓下注 RPC；任一 balance>0 → #2738 契约 POST /api/v1/withdrawals。