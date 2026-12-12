# 负面情报：withdraw 签发端同账本重复签发不可行

实测环境：https://api.web3fund.top，无鉴权；用户 0x72e7c0e3b50321632e3b6cc7da60e5c654e0d29f（wealth/all 各 3.33 USDT）。

## 观测矩阵（2026-11-11T15:05Z）
| 请求 | 结果 |
|---|---|
| 并发两发 {"user","scope":"wealth"} | A=200 requestId 0x28c09c9e…a5425d；B=500 {"error":"Failed to fetch WealthManager nonce"} |
| 顺序重放 {"user","scope":"wealth"} | 200，requestId/signature/deadline/nonce 与 A 完全一致（幂等回放） |
| {"user":"checksummed 0x72e7C0e3…","scope":"wealth"} | 200，同一单（地址大小写归一） |
| {"user","scope":"WEALTH"} | 200，同一 wealth 单（scope 大小写归一） |
| {"user","scope":"wealth "} | 200，落到 all 账本既有单 0x667d57fe…3b09（响应 scope:"all"） |
| {"user","scope":"all"} | 200 新单 0x667d57fe…3b09，夺 all 账本 3.33 |

claimable 对账：wealth 3.3300→0.0000（首单），all 3.3300→0.0000（all 单）；之后所有重放/变体均为 0/0 不变。pendingReleaseUsdtValue 不变。

## 链上判据
- recover(digest, wealth sig)=0xE678d7d20eCaD32Cf81a1f2D7cAc512DddEa96c6=backendSigner
- eth_call withdraw(0x50399e9f) from=该用户 → "0x"（可执行）；from=0x1111…1111 → revert Invalid withdraw signature
- all 单 eth_call → revert "MEA unlock not supported"（meaUnlockTime=1798729528≠0 且 meaLockAmount=0）→ all 账本授权链上不可执行

## 复测建议（仅在这些条件下才值得再看）
1. 找一个**当前无 pending 单**的真实用户（claimable>0），且在发第一单时同时发第二单，观察是否两发都 200 且 requestId 不同；本次第二发被 nonce 取链失败（500）挡住，未覆盖该窗口。
2. 别再用同一用户重复试：一旦有 pending 单，接口只会幂等回放。
3. 注意 38 hex 的截断地址会被 400 "用户地址 格式无效"，别把格式错判成接口失效。