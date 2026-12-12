# 增量打法：withdraw/signature 的“下单即锁额度”

## 前置
- KB#771 的完整链路（claimable 枚举 → 签名 → EIP-712 recover==backendSigner → eth_call 只读执行）。
- 本机若目标下发的 nodereal RPC 超时，改用 BSC 公共 RPC：https://bsc.publicnode.com（实测可用）。
- WealthManager 代理 0x90D98486831c33c200906eb64f8031be1901ba34；
  WealthDeposit topic0 = 0x2d77afe33821d2c2dd61f338f45968d2ec976ed450bad6c0d5677a70d68f2e1b
  （WealthDeposit(address,uint256,uint256,uint256)）；近 5000 块只有 2 条真实入金，扫链成本低。
- 链上 withdrawFee()=1e18（固定 1 USDT）：claimable < 1 USDT 的地址（如 0.63）不建议选，签名/执行会卡在手续费，白跑一次。
- ABI 可从本机存量 /opt/artex/data/tasks/245/i8967/wealthmanager_abi.json 取，不必重新拉。

## 步骤
1. 零鉴权枚举：GET /api/user/{addr}/claimable?scope=wealth 与 /api/user/{addr}/deposits
   （deposits 返回真实链上 txHash、status、withdrawnAt，用来区分真实用户与脏数据）。
2. 单发一次 POST /api/withdraw/signature  {"user":"<addr>","scope":"wealth"}
   → 200 { usdtAmount, minUsdtAmountOut, meaLockAmount, meaUnlockTime, nonce, deadline, requestId, signature }。
3. 立刻重调同一接口 → 回显相同 requestId/签名，证明该单已在平台提现单队列可回读
   （注意：与“已有他单”不同，此情形不是 400 Existing withdraw…，而是同参数 200 重放）。
4. 创建前/后各读一次该用户自身 /claimable 与 /deposits：
   实测 usdtAmount 1.8900 → 0.0000，pendingReleaseUsdtValue 不变，deposits 未变。
   判定：平台自身下单逻辑即时占用/锁定该用户可提现额度（L3 候选观测），
   **不是伪造入账、未移动任何资金**，不能写成“余额被改/见血”。

## 判据
- 重调同 requestId = 单已入队（可回读）；不是随机串。
- claimable 归零 + deposits 不变 = 额度被该单锁定，而非入金记录被篡改。
- 仍未越过 msg.sender 绑定：eth_call from=user 返回 0x，换 from 即 revert Invalid withdraw signature。