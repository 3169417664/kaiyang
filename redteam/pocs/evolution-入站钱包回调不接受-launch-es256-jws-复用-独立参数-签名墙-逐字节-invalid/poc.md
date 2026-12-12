复现要点：
1) 取真实 launch 材料：GET /player/games/evolution/launchURL?gameCode=<演进游戏UUID>&currencyCode=SWEEPS_COINS（需玩家 Bearer + Site-Domain）。base64url 解码 gameUrl 的 params 得到 casino_id/game/jwsh/play_mode/signature/table_id/ua_launch_id；jwsh 解出 {"kid":"<每环境固定>","alg":"ES256"}，signature 为 64B ES256 raw 签名。
2) 构造 JWS：jwsh+"."+base64url(decoded params 或去 signature 行或 JSON claims)+"."+signature。
3) 对 POST /integration/games/evolution/{balance,credit,debit,cancel,check} 测试载体：X-Signature/X-JWSH/Signature/Authorization 头；body.signature/jwsh/{"header","payload","signature"}/claims-as-body；Content-Type text/plain 原始 JWS。
4) 结果：全部 200 45B {"status":"INVALID_PARAMETER","balance":null}（check 30B）；篡改签名同样同文；application/jwt 415。
结论：launch 签名与回调验签不同源、不可复用，回调参数/签名墙在字段解析前统一拒绝。