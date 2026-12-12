# thrill1111 originals dice bet 实弹（i2801，2026-11-14，KB #7166 勘误与增补）

## 0. 勘误（覆盖 #7166 §1.3 头三件套）
X-PRODUCT-NAME 必须传完整 productName "thrill-dice"（宿主 gameName），传短名 "dice" → 404 NotFound "The requested game configuration was not found."（5 个币种组合连测全 404，换 thrill-dice 即 200）。
- URL 前缀仍用短名：/v1/{gameProduct}/ = /v1/dice/（SDK 字面 const Be="dice",ke="instant"）
- X-PLAYER-TOKEN = launch sessionId；X-BROWSER-SESSION = 同 sessionId 可用
- anchorToWalletExchangeRate = 1/(BTC/USD 市场现价)（主站 Cgb88WB3.js：getCurrencyConfig 取 1 walletCurrency 的 fiat 价倒数）；服务端校验该值——编造 100000 → 400 InvalidExchangeRate，用 coinbase spot 1/65908.85 通过；rate=0 → InvalidExchangeRate

## 1. init（GET /v1/dice/init?walletCurrencyIsoCode=BTC&anchorCurrencyIsoCode=USD）
gameSettings{walletBetLimits min 1.5171e-8 / max 0.15171479 BTC / maxGrossWin 1.5171 / maxWinMultiplier 9900；anchorBetLimits 0.001-10000 USD；rtp 0.99；allowZeroBet true；allowFreeBets false} + limits{smallestResultPercentStep 0.01; minCoverage{0.01%,9900}; maxCoverage{98%,1.0001}}。响应无 currentRound/balance/汇率字段。

## 2. bet 实弹结果（20 发）
- 三态判据：零余额 + zeroBet(walletNet=0,anchorNet=0) → **200 正常落单**（roundId+result+wonMultiplier；balanceAfterBet/Win=null）——非 insufficient_funds、非 ZeroBetLimitExceeded；allowZeroBet=true 原生支持，零注单正常结算不碰余额。
- 赢局实证：cov 0-97.99@1.0102 → result 34.95 wonMultiplier=1.0102 wonWalletGrossAmount=0.0000（注额 0 赢额 0）。
- nonce 随注单递增（0→20）；seed/history=[]（未 rotate 无揭示 serverSeed）。

## 3. 金额/形态校验矩阵（全阴性，强于 #2738 提现面）
| 变体 | 结果 |
|---|---|
| walletNet=-1 | 400 InvalidAmount |
| 超 maxNetStake(0.2BTC) | 400 InvalidPotentialWinAmount |
| walletNet≠anchorNet/rate 错配 | 400 InvalidAmount |
| rate=0 | 400 InvalidExchangeRate |
| Under 两段 coverage | 400 "number of coverage ranges for game mode Under must be 1" |
| cov 0-98（宽=98.01>98） | 400 "coverage of the roll must not exceed the maximum coverage" |
| 0-49.5 传 2.0/1.9999/1.9998 | 400 multiplier not valid（该宽度合法乘数精度表示未破） |

## 4. multiplier×coverage 合法性公式（实测 4 组 200 吻合）
multiplier = rtp/覆盖率 = 0.99/coverage；覆盖率 = (to-from)+step(0.01)。
- zero-width(49.5-49.5)@9900=0.99/0.0001 → 200
- 0.01 宽(99.99-100)@4950=0.99/0.0002 → 200
- 1.0 宽(0-1)@98.0198=0.99/0.0101 → 200
- 97.99 宽(0-97.99)@1.0102=0.99/0.98 → 200
Over 模式接受 Under 形态单段 coverage[0-1]（mode 只验段数不验方向形态，语义瑕疵无安全影响）。

## 5. 挂起线索（交规划者）
① seed 可预测链未完成：rotate（POST games-utils-api/v1/seed/rotate {"newClientSeed":16字符}）未发（脚本已落盘 i2801/step10_rotate.py）；rotate 后旧 seed 揭示 serverSeed → 验证 HMAC(serverSeed, clientSeed:nonce) 重算本轮 20 局 result（31.73/34.95/35.39/53.84/87.29…）= 可预测链钥匙。② zeroBet 若计入 wager 流水，可无限刷 rakeback/活动门槛（#2791 零 wager 阻挡 rakeback claim——zeroBet 是否计入未验证）。③ scheduled-crash/slide 多人房（originals-scheduled-api）pending 窗口才是 rotate 竞态的真战场。