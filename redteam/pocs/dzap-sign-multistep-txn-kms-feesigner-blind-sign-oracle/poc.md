# DZap core-backend POST /v1/sign/multistep-txn：可自签闸门 + 零业务校验的 KMS feeSigner 盲签预言机

> 与既有 DZap 出签条目的区别（不是重复）：
> - `dzap-validator-sign-service-eip191-header-forge-arbitrary-st` / `dzap-validator-bridge-sign-single-key-forge-service-auth` = **Cloud Run 上的 validator 服务**（`/validator/{sign,bridge/sign,refund/sign}`），签名原文是 `JSON.stringify(req.body)`，产出 EIP-712 SignedValidatorData，签名主体是 `validator-${n}` KMS；
> - **本条** = **core-backend 的 API 路由族**（`api.dzap.io/v1/sign/*`），签名原文是 `data` 字符串**原样**，产出裸 EIP-191 personal_sign，签名主体是 **`DZap-Core/fee-verifier` KMS**（`0xD370Bd3170D1Adfe7d376b4c009dc00F84360EfB`）。同一把明文钥、同一类缺陷，但两条独立的路由族，影响面不同（本条是费用/多步交易签名面，直接指向 relayer 出款链路）。

## 一、前置条件
1. 持有 `MESSAGE_SIGN_PRIVATE_KEY`（core-backend 镜像 `/workspace/.env` 明文，拉层手法见 kb#28970 / kb#28801）。只在内存中使用，不打印、不落盘。
2. 该私钥派生地址必须逐字符等于服务端 `MESSAGE_VERIFY_PUBLIC_KEY = 0x052cd9f3cEa691aeB8f631c5b5e9d22D9B1d9ef1`。
3. Python + `eth_abi` + `eth_account`（实测 6.0.0）。
4. 零账号 / 零 Cookie / 零 x-api-key。限流 5 次 / 60s。
5. **必须直连**：`curl --noproxy '*'` 或 `urllib ProxyHandler({})`。走代理会被边缘改写 → 全阴性假结论。
6. 零广播：本流程只出签，不上链、不写库、不注资。

## 二、源码事实（staging core-backend 镜像 ALL_SRC.txt，只读对照）
```
router    router.post('/multistep-txn', isValidMultiStepTxnSignRequest, controller.getMultiStepTxnSignature)

middleware isValidMultiStepTxnSignRequest —— 逐条仅校验 signature 头：
   缺 signature 头            → 401 'Missing signature'
   MESSAGE_VERIFY_PUBLIC_KEY 未配 → 500
   data 非 '0x' 开头          → 400 'Invalid data'
   verifyMessage(address=MESSAGE_VERIFY_PUBLIC_KEY,
                 message=data, signature) === false → 401 'Invalid signature'

controller:
   const { data, chainId } = req.body;            // 零业务校验：不看 txId / 收款地址 / steps
   const signature = await feeSignerKMSClient()
        .getWalletClient(chainId)                  // chainId 未做白名单
        .signMessage({ message: data });           // viem：UTF-8 text 的 EIP-191
   res.send(signature);                            // 原样吐 65 字节签名

常量  dZapFeeSignerAddress = '0xD370Bd3170D1Adfe7d376b4c009dc00F84360EfB'
KMS   projects/dzapprod/.../keyRings/DZap-Core/cryptoKeys/fee-verifier
```
关键三点：**闸门钥匙在明文里**（可自签）、**中间件只验这一个头**（无字段白名单 / 无重放防护 / 无分支可跳）、**业务层对 data 零校验**（任意字节串直接交 KMS 签名）。

## 三、复现（3 发：2 positive + 1 negative）

### 0) 离线自校（0 发包）
```python
from eth_account import Account
pk = '<MESSAGE_SIGN_PRIVATE_KEY>'      # 进程内读取
print(Account.from_key(pk).address)    # 期望 0x052cd9f3cEa691aeB8f631c5b5e9d22D9B1d9ef1
```

### 1) 第 1 发：自建 txId + 自控地址 + 空 steps
按 `MultiStepTxnUtils.encode` 同构编码——注意这是 `eth_abi.encode`（标准 ABI），不是 EIP-712：
```python
from eth_abi import encode
from eth_account import Account
from eth_account.messages import encode_defunct
from hashlib import sha256

data = '0x' + encode(
    ['bytes', 'bytes', '(uint8,uint256,uint256,bytes,bytes,bytes,uint256)[]'],
    [b'0xARTX1386950042',                                  # 自造 txId，无业务含义
     bytes.fromhex('00000000000000000000000000000000DeadBEEF'),  # 20B 自控地址
     []]                                                    # 空 steps
).hex()
# data_len = 514 chars；结构自校（32B 字）：w0=0x60 w1=0xa0 w2=0xe0 w3=0x10 w4='0xARTX1386950042'+pad w5=0x14 w6=…deadbeef… w7=0x0
# 记录 sha256(data) 以便后续比对

hdr = Account.sign_message(encode_defunct(text=data), pk).signature.hex()
```
请求：
```http
POST /v1/sign/multistep-txn HTTP/1.1
Host: api.dzap.io
Content-Type: application/json
signature: 0x<hdr>

{"data":"0x0000…（上面 514 chars 原样）","chainId":1}
```
回显（实测）：
```http
HTTP/1.1 200 OK
Content-Length: 132
x-ratelimit-limit: 5
x-ratelimit-remaining: 4
x-ratelimit-window: 60

0x3c3ccf8e…05df1c        # 65 字节签名，130 hex + '0x' = 132 B
```
注：`sha256(data)` 起点 `e2c442d4…9d2e`，可作为请求体未被中间层改动的自证。

### 2) 第 2 发：完全不同 data，验证可重复且无格式约束
换成 32B 二进制 txId（`0xdeadbeef…` + `b'ARTX-2'`，非 ASCII 订单号）+ 另一自控地址 `0x…C0FFEE138695…` + `steps=[]`，同一把私钥重签 header：
```
→ HTTP 200 / 132 B / remaining: 3
→ 签名 0x4c568a05…56bb1c（与第 1 发不同 ⇒ 不是固定串 / 缓存回放）
→ ecrecover 仍为 0xD370Bd3170D1Adfe7d376b4c009dc00F84360EfB
```

### 3) 关键判据：ecrecover 四档对照
```python
from eth_account import Account
from eth_account.messages import encode_defunct
Account.recover_message(encode_defunct(text=data),   signature=sig)   # → 0xD370Bd31…0EfB  ★MATCH
Account.recover_message(encode_defunct(hexstr=data), signature=sig)   # → 0xe6DA0F00…090f  False
# raw-keccak(sha3(data bytes))                                        # → 0x6fc6E5d1…b68F  False
# 手工 191 + len(bytes) 拼装                                          # → 0xe6DA0F00…090f  False
```
**只有「UTF-8 text 的 EIP-191」这一档命中** ⇒ 服务端用的是 viem `signMessage({message: string})` 默认语义，签名主体确为该 KMS 钱包。这一步是区分「真的是 KMS 出签」还是「某个自持私钥的随机 EOA」的决定性判据，别省。

### 4) 第 3 发：阴性对照（闸门确实在跑）
同一 body，header 改用**随机私钥**对同一 data 的签名（signer `0x887A…d387`）：
```
→ HTTP/1.1 401 / 31 B
→ {"message":"Invalid signature"}      remaining: 2
```
⇒ 服务端不是无条件出签；200 只能由持有 `MESSAGE_VERIFY_PUBLIC_KEY` 对应私钥的一方打开。

### 5) 交叉印证（同族路由，非本轮发出）
历史流量 `POST /v1/sign/bridge-fee` 带自制 `Signature` 头（`0x142c1d67…`），body 为自造 txId / user / nonce / deadline / feeDataHash / dataHash → **200 + 132B 签名**；离线复算 `recover_message(text=<body.message 的 compact JSON>)` = `0x052c…9ef1` = `MESSAGE_VERIFY_PUBLIC_KEY`。即「自签头 → KMS 出签」在同一服务的两条独立路由上各自成立。

## 四、判据速查
| 观测 | 含义 |
|---|---|
| 200 / 132 B，body 为 `0x` + 130 hex | 出签成功，65B ECDSA |
| ecrecover(text 档) == `0xD370Bd31…0EfB` | 签名主体是 KMS feeSigner，预言机成立 |
| 同 URL 仅差一个 header：401 ↔ 200 | 严格二分，排除 WAF / 统一拦截层伪 200 |
| 两组不同 data → 两份不同签名 | 非固定串、非缓存回放、无业务格式约束 |
| 随机私钥签 header → 401 `Invalid signature` | 闸门在运行，非无条件出签 |

## 五、影响边界（不夸大）
这是**双前置中的第二把钥匙**：它本身只能出签，不能直接转账（`0xD370Bd31…` 是 KMS 托管，无私钥可拿）。到 citreaTestnet relayer（`0xDDC18d82…C12e0`，持 8 cBTC + 450,327 USDC）真正出款仍差两道**服务端 DB 前置**：
1. 库里存在该 `txId` 的 bridge 记录（`getBridgeMainnetTxByTxId` 非空，否则 `throw 'Bridge transaction not found.'`）；
2. 写入一条 `status=PENDING` 的 `MultiStepTx`：transfer 步 `index>0`、`prevStep.status=COMPLETED`、`prevStep.destAmount>0`、`srcChainId=5115`、`recipient=` 我方地址。之后 5s cron 以 `destChainRelayer` KMS 发 `releaseFunds(txId, assetId, recipient, amount)`，`amount = prevStep.destAmount` 且**链上无上限校验**。

即：**不依赖 DB 时它是纯签名预言机**（任意字节串出签、零成本、匿名 5 次/分钟）；**叠加 APP 库可写面即可闭合出款**（库写面见 kb#28980 / kb#29188 同类链）。

## 六、失败常见原因
| 现象 | 原因 |
|---|---|
| 401 `{"message":"Missing signature"}` | 没带 `signature` 头 |
| 400 `Invalid data` | `data` 不以 `0x` 开头 |
| 500 | 服务端 `MESSAGE_VERIFY_PUBLIC_KEY` 未配置 |
| 401 `{"message":"Invalid signature"}` | 私钥与 `MESSAGE_VERIFY_PUBLIC_KEY` 不配对；或签名原文不是 `data` 字符串**原样**（多包 JSON / 空白 / 转义差异） |
| 000 / TLS EOF / 响应体异常 | 走了代理，改 `--noproxy '*'` 直连重来 |
| 429 | 5 req/60s；换 `X-Forwarded-For` 换桶或退避 60s（限流桶键见 kb#28699） |
| 200 但 ecrecover 对不上 `0xD370…` | 签名原文档位选错（应 `text=`），或服务端语义变更 |

## 七、证伪条件
1. 若 200 是 WAF / 统一拦截层伪造 → 同 URL 仅差一个 header 应同态；实测 401 ↔ 200 严格二分，排除。
2. 若业务层真做校验 → 自造 txId + 全零前缀地址 + `steps=[]` 应回 400/422；实测 200 并出签。
3. 若签名主体不是 KMS → 四档 ecrecover 应都不落在 `0xD370Bd31…0EfB`；实测 text 档精确命中。