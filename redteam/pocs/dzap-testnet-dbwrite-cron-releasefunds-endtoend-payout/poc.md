# Testnet 库写 → */5s cron → KMS 热钱包 releaseFunds 实到账（端到端）

## 0. 结论

在 `Testnet.multisteptxns` 与 `Testnet.bridgetxns` 各插 **1 条**自建记录（`txId` 为自编 ASCII 订单号）后 **17 秒**，平台 */5s cron 用 **KMS 热钱包**广播 `relayer.releaseFunds(txId, assetId, recipient, amount)`，把 relayer 自持的 USDC 实际打到记录内的 recipient。

四个实参（txId / assetId / recipient / amount）逐字来自库内 **未签名**字段。原因：`srcChainId == destChainId == 5115` 时该 step 被 `encodeAbiParameters` 整条剔除，feeSigner 的签名域只剩 `txId + account`，**对 recipient / assetId / amount 没有任何背书**。

⇒ 「一条库写」= 「平台热钱包向任意地址付任意金额」。

## 1. 适用面与前置条件

EVM 多链聚合器 / 桥的「多步交易 + 平台代发」架构：库表驱动 cron → relayer → `releaseFunds`。
同类判据（结构指纹）：同时存在 `*.multisteptxns` 与 `*.bridgetxns` 两张表、状态机 `PENDING/COMPLETED`、`retryCount`、`lockedUntil`、`failureReasons`、`lockedBy`。

| 项 | 要求 |
|---|---|
| DB | `TESTNET_DATABASE_URL`（Atlas），账号可 insert；本例角色 atlasAdmin（见 kb#29557） |
| 签名私钥 | `MESSAGE_SIGN_PRIVATE_KEY`，派生地址逐字符等于 `MESSAGE_VERIFY_PUBLIC_KEY`（取法见 kb#28970 / kb#28972） |
| 真实链上 hash | 一条**真实可查**的 5115 交易 hash，同时填 `srcTxnHash` / `destTxnHash` |
| recipient | 一次性新建 EOA，不要用真实用户地址 |
| 网络 | 直连：`curl --noproxy '*'` 或 `ProxyHandler({})`；TLS 用系统 CA（`SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt`），清空 `*_PROXY` |

## 2. 复现步骤

### ① 基线（只读）

```bash
curl -sS --noproxy '*' \
  "https://explorer.testnet.citrea.xyz/api/v2/addresses/<RELAYER>/transactions?limit=50"
```

判据：返回 200，items 全部 `method=0xce799dc0`；记录写入前最新一笔的时间与 hash。

> **反证价值（最容易被误判的一条）**：若 relayer 已连续数月无新 `releaseFunds`，**不能**据此断言 cron 停摆。先看库内 PENDING 是否全部 `retryCount=3` 顶格 —— 那是 `retryCount<3` 过滤器的效果，cron 仍活着。

### ② 出签（非必须，仅用于拿到 `multisteptxns.signature`）

```
encodeAbiParameters(
  [(bytes txId), (bytes account), (tuple[] steps)],
  [txIdHex, ephAddress, stepsFiltered]
)
```

- `txId` 是 **32 字节 ASCII 右零填充**，不是 keccak：`"0x<ORDERNO>"` → `0x3078…0000`
- `stepsFiltered`：`srcChainId == destChainId == 5115` 的 step 被**整条剔除** ⇒ 实际为 `[]`，编码结果 256B
- 对该 256B data 做 EIP-191 `personal_sign` → 65B 签名

```bash
curl -sS --noproxy '*' -X POST "https://api.dzap.io/v1/sign/multistep-txn" \
  -H 'Content-Type: application/json' \
  -H "signature: 0x<65B 自签>" \
  -d '{"data":"0x<256B>","chainId":5115}'
```

判据：HTTP 200，body 为 132B hex（65B 签名）；离线 `ecrecover` 应等于 feeSigner 地址（本例 `0xD370Bd31…0EfB`），`verifyMessage=true`。

### ③ 写 2 条记录

写入前先确认 `txId` 未被占用（`count_documents({txId}) == 0`）。

```
Testnet.multisteptxns.insertOne({
  txId, pair,
  account:  "<一次性 EOA>",          // ★ 缺此字段 → 必报 'Database data does not match the signature.'
  status: "PENDING", retryCount: 0, lockedUntil: null,
  signature: "<②的 65B>",
  steps: [
    { index:0, status:"COMPLETED", action:"bridge", destAmount:"100000", ... },
    { index:1, status:"PENDING",   action:"transfer",
      srcChainId:5115, destChainId:5115,
      srcToken: "<token>", destToken: "<同一 token>",
      srcTxnHash: "<真实 hash>", destTxnHash: "<同一 hash>",
      recipient: "<一次性 EOA>", refundee: "<同一 EOA>",
      srcAmount: minSrcAmount: destAmount: minDestAmount: "100000",
      provider: "garden" }
  ]
})

Testnet.bridgetxns.insertOne({
  id: txId,                            // ★ 主键是 id，不是 _id
  destTokens: [{ chainId:5115, address:"<token>" }],   // ★ 缺 → 抛 'Destination token not found…'
  srcTokens:  [{ chainId:5115, address:"<token>" }],
  totalSrcAmountUSD: 0.1,
  account: "<一次性 EOA>", integratorId: "<integrator>",
  chainId: 5115, txHash: "<真实 hash>",
  status: [{ pair, provider:"garden", recipient:"<一次性 EOA>",
             srcAmount, destAmount, isMultiStepTxn:true, txHash,
             allowUserTxOnDestChain:false }]
})
```

### ④ 观察 cron 拾取

每 10s `findOne({txId})` 一次。判据（全部满足才算一次通过）：

- `status` → `COMPLETED`
- `retryCount` 仍为 0，`failureReasons: []`
- `lockedBy` / `lockedUntil` / `updatedAt` 有值
- `steps` 全部 `COMPLETED`

若出现 `Bridge transaction not found.` → `srcTxnHash` 不真实；`Database data does not match the signature.` → `account` 缺失或签名域与 encode 不一致。

### ⑤ 链上核对

```bash
# eth_getTransactionByHash / eth_getTransactionReceipt
```

判据：

- `status = 0x1`
- `from` = KMS 热钱包，`to` = relayer，`selector = 0xce799dc0`（`releaseFunds(bytes32,address,address,uint256)`）
- `arg0..arg3` 与库内 `txId` / `assetId(destToken)` / `recipient` / `destAmount` **逐字相等**
- `Transfer` 日志：`from=relayer to=recipient value=destAmount`

### ⑥ 余额差

```bash
# eth_call 0x70a08231（balanceOf）对 recipient 与 relayer 各取一次，写入前后对比
```

判据：recipient `+destAmount`（最小单位），relayer `−destAmount`，逐字对冲。

### ⑦ 清理

按自建 `txId` / `id` 各 `deleteOne`，回读计数 0；集合总数与 PENDING 数应与写前逐字一致。

## 3. 判据汇总（三条缺一不可）

1. 库内 `status` 变 `COMPLETED` 且 `failureReasons` 为空（cron **真拾取**）
2. 链上 tx `status=0x1` 且 `selector=0xce799dc0`（平台热钱包**真出款**）
3. recipient 余额 `+amount`、relayer `−amount`（**实际到账**）

## 4. 失败原因速查

| 现象 | 原因 / 处理 |
|---|---|
| 写入后一直 `PENDING`，`updatedAt` 不变 | `retryCount` 已 ≥3 被过滤器刷掉；或 `lockedUntil` 未过；或该 txId 之前有过失败历史 |
| `failureReasons` 含 `Bridge transaction not found.` | `srcTxnHash` 不是真实可查交易 |
| `failureReasons` 含 `Database data does not match the signature.` | `multisteptxns` 缺 `account`；或签名域与 encode 不一致 |
| 抛 `Destination token not found…` | `bridgetxns` 缺 `destTokens` |
| 交易 revert / 金额 0 | relayer 该 token 余额不足；或 decimals 弄错（USDC 6 位） |
| 全部 `000` / TLS EOF | 走了代理；`--noproxy '*'` + 系统 CA |
| `ServerSelectionTimeout` | Atlas IP Access List 未放行 |

## 5. 证伪条件

换一条**从未出现过**的 txId 重放同一流程，若 cron 不拾取（`updatedAt` 不变 / 始终 PENDING），本结论不成立。

## 6. 合规边界

- 0 自签名上链、0 广播、0 注资：上链全部由平台 KMS 代发
- 只写自建 txId 的 2 条记录，并在同会话删除、回读 0
- recipient 仅用一次性自建 EOA
- 不触碰任何既有记录；业务面串行 ≥1s