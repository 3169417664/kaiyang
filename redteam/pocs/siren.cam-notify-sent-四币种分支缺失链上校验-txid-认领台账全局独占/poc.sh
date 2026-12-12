【判据】同一随机 64-hex 在 SOL/ETH/LTC/TRON 订单上返回 200 + "Deposit claim recorded and verified on blockchain." 并写 claimedTxid，在 BTC 订单上返回 400 + "Transaction hash was not found on the Bitcoin network." → 四币种分支缺失链上核对。
【关键否定结论】认领只写 claimedTxid，不推进 isPaid/credentials。用真实链上入账（金额 15 倍于应付、确实打入同一商户地址）认领到自建 4.99 USD 单，status 仍 awaiting_deposit、credentials=null → 这条缺陷不构成零元获卡通道，别在此方向反复烧时间。
【真实危害】① 真实入账可被匿名零成本抢注到免费单并永久锁死（真实买家 400，无自助解除）；② 400 文案明文回显占用者 orderId，构成 txid→orderId 反查 oracle，可衔接无鉴权 /api/checkout/status 读他人订单凭据。
【坑】该站 TLS1.3 握手常 unexpected eof，必须 --tlsv1.2 --tls-max 1.2；HTTP/1.1 可能 403/000，优先 HTTP/2；notify-sent 有 nginx 429 限流，请求间隔 ≥2s。
【复用】任何「手动上报 txid」型 crypto checkout 都可先做「同值跨币种差分」：一个必然不存在的 hash 投给所有币种订单，谁回 verified 谁没查链。