关键请求（生产实测）：
POST https://api.production.rgs.rubygames.tech/platforms/example/login
{"token":"<alg=none header>.<payload uid+currency>.","currency":"POINTS","gameCode":"paddys-cauldron-chaos"}
→ 200, accounts POINTS/SWEEP_TICKETS 各 1,000,000

POST /platforms/example/games/statefulGames/start
{"gameCode":"paddys-cauldron-chaos","config":"easy","bets":[{"betAmount":10000,"currency":"SWEEP_TICKETS"}]}
→ 200 gameId=...

POST /platforms/peakplay/games/statefulGames/action   (Bearer 真实 peakplay RGS session)
{"gameCode":"paddys-cauldron-chaos","gameId":"<example gameId>","action":{"action":"pick-pot","potIndex":0}}
→ 200 lastOutcome=gold, isComplete=false
POST 同上 {"action":{"action":"settle"}}
→ 200 {"paytableResult":{"amountWon":14000},"accounts":[{"balance":57428,"currency":"SWEEP_TICKETS"}]}

GET https://api.production.rubyscion.tech/player/balance (Site-Domain: play.peakplay.com)
→ WON_EMERALDS 14.28→574.28

注意：betAmount 白名单 10..10000；每轮换新 example uid；出金先 geolocation challenge（xpoint），再 sumsub KYC。