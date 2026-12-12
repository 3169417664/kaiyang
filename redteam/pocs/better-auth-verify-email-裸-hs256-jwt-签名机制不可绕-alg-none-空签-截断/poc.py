目标端点：GET https://cardcrypted.com/api/auth/verify-email?token=<JWT>

矩阵与实测结果（每条间隔 2.5s，直连 --noproxy '*'）：
00 garbage.notatoken.xxx                         401 INVALID_TOKEN
01 真签名 + 已过期（未改动）                      401 TOKEN_EXPIRED   <- 对照，证明签名先过
02 {"alg":"none","typ":"JWT"} + 空签名(带尾点)    401 INVALID_TOKEN
03 {"alg":"none"} 两段式（无签名段）              401 INVALID_TOKEN
04 HS256 空签名                                   401 INVALID_TOKEN
05 HS256 单字符签名 "A"                           401 INVALID_TOKEN
06 真签名截断 8 字符                              401 INVALID_TOKEN
07 真签名截断 16 字符                             401 INVALID_TOKEN
08 保留原签名，email=business@cardcrypted.com     401 INVALID_TOKEN
09 保留原签名，email=support@cardcrypted.com      401 INVALID_TOKEN
10 保留原签名，email=admin@cardcrypted.com        401 INVALID_TOKEN
11 保留原签名，exp=2030-01-01                     401 INVALID_TOKEN
12 保留原签名，email=business@ 且 exp=2030        401 INVALID_TOKEN

全部响应无 Set-Cookie __Secure-better-auth.session_token，get-session 补验触发 0 次。