# DZap `POST /v1/gasless/executeTx`：零鉴权入口 + 库写权 = KMS 代付任意 calldata

> **一句话**：这条链路本身**没有任何鉴权**，但它取的不是请求体里的参数，
> 而是按 `txId` 从数据库 `GaslessParams` 集合取 `encodedData`。所以完整的准入面是
> **「库写权限 + 零鉴权 HTTP」** 两件事，缺一件都不成立。
> 只有 HTTP 没有库写权 ⇒ 只能触发别人预置好的交易，**不要**报「任意代发」。
>
> 关系：本条是 kb#28992 第 6 节第 3 点的**源码级展开**（那边只有一段结论式描述）；
> 合约侧的 takeFee 无上限见 kb#29191，服务端签名域不覆盖金额见 kb#28720。三者是不同层面，别混。

---

## 1. 准入面（逐行，2026-11-12 生产归档 HEAD 521e1422）

### 1.1 路由：整条链上只有两个 handler

```
src/app/gasless/router.ts
:1  import GaslessController from './controller';
:3  import { validateGaslessRequest } from './middleware';
:8  gaslessRouter.post('/executeTx', validateGaslessRequest, controller.executeTx);
```

全文件只有这一条路由、只有两个 handler。
**没有** `apiKey` / `requireApiKey` / `MESSAGE_VERIFY_PUBLIC_KEY` 校验 / session 中间件。

### 1.2 中间件：73 行，只查"有没有"，不查"对不对"

```
src/app/gasless/middleware.ts
:10  if (!request.chainId || !isValidSrcChainId(request.chainId, Services.SwapBridge))
         → 400 'Invalid source chain'
:18  if (!request.permit)                        → 400 'permit is required'
:26  if ('permitData' in request.permit) {
:29    if (!permitData || !gaslessIntentDeadline || !gaslessIntentSignature)
         → 400 'EIP2612 permit requires permitData, deadline, and signature'
:51  } else if ('batchPermitData' in request.permit) { :52 if (!batchPermitData) → 400 }
:58  else                                        → 400 'Invalid permit type'
:65  if (!request.txId)                          → 400 'TxId is required'
:73  next();
```

判读要点：
- 对资金字段 `user / recipient / integratorFeeAmount / protocolFeeAmount / callTo / swapCallData / isDirectTransfer` **零校验**；
- 对 `permitData / gaslessIntentDeadline / gaslessIntentSignature` **只判非空，不验签**；
- 全文没有任何鉴权分支 ⇒ 这是公网匿名可达入口。

### 1.3 控制器：原样下传

```
src/app/gasless/controller.ts
:18  const request = req.body as ExecuteTxParams;
:19  const response = await this.gaslessTransactionExecutor.execute(request);
:20-25  if (response.status === STATUS.error)
          throw new CustomException({ statusCode: 417, data: response,
            message: response?.error?.message ?? 'Failed to build transaction' });
```

⇒ body 逐字段进入执行器；错误经 **417** 回显原始错误文本，
这一点很有用：**417 的 error message 就是逐组差分定位的 oracle**。

---

## 2. 数据面：参数从库里来，不从 body 来

```
src/database/models.ts
:132-139  export const GaslessParams = (req) => {
            if ('isTestnet' in req && req.isTestnet) return testnetDb.model('GaslessParams', GaslessParamsSchema);
            else if ('chainId' in req && isTestnet(req.chainId)) return testnetDb...;
            return mainnetDb.model<GaslessParamsData>('GaslessParams', GaslessParamsSchema);
          }
```

- `chainId=137` ⇒ **mainnetDb**，集合名 `GaslessParams`（Mongoose model 名，大小写敏感）。
- 执行器链路：`executeTx → getGaslessTxParamsById(txId)`（跨库 `findOneAcrossDbs`）
  → 取 `{ encodedData, value, sources }` → `decodeAndInjectPermitToGaslessCallData` 注入 permit
  → 用 **GCP KMS 的 gasless-executor 钱包** `sendTransaction` 代付。

**结论**：能写的那个集合才是真正的承重点。
`executeTx` 只是执行器；攻击面评估顺序应当是
**库写权限 → 能否投递 txId/encodedData → KMS IAM**，而不是在后台 HTTP 面上找写接口。

---

## 3. 离线复现 calldata 需要的精确口径

### 3.1 EIP-712 签名域

```
src/common/constants/feeConfig.ts
:3   signedFeeDataPrimaryType = 'SignedFeeData'
:5-9 feeConfigDomain = {
        name: 'DZapVerifier',
        version: '1',
        salt: keccak256(encodePacked(['string'], ['DZap-v0.1'])),
      }
      // chainId 与 verifyingContract(=diamond) 由调用侧补
```

### 3.2 空 permit 的合法编码形态

```
src/common/constants/permit.ts
:4  DEFAULT_PERMIT_DATA = encodeAbiParameters(parseAbiParameters('uint8, bytes'),
                                               [V2PermitType.PERMIT, '0x'])
```

⇒ **不是裸 `'0x'`**，必须是 `abi.encode(uint8 枚举值, bytes='0x')`。
写成裸 `0x` 会在注入/解码阶段失败，看起来像"签名不对"，实际是编码形态错。

---

## 4. 合约侧机理：`isDirectTransfer` 必须为 `true`

```
contracts/Shared/Libraries/LibSwap.sol   (全文 48 行)
:24  address recipient = _swapExecutionData.isDirectTransfer ? _recipient : address(this);
:25  uint256 initialToBalance = LibAsset.getBalance(_to, recipient);
:34  (bool success, bytes memory res) = _swapExecutionData.callTo.call{value: nativeValue}(_swapExecutionData.swapCallData);
:44  returnToAmount = LibAsset.getBalance(_to, recipient) - initialToBalance;   // 无符号减法
:45  if (returnToAmount < _minToAmount) revert SlippageTooHigh(_minToAmount, returnToAmount);
:46  if (!_swapExecutionData.isDirectTransfer && _recipient != address(this))
         LibAsset.transferToken(_to, _recipient, returnToAmount);
```

- `swapCallData = 0x` 的 no-op 不产生余额增量 ⇒ `returnToAmount = 0`；
- `isDirectTransfer = false` 时测量基准是 diamond 自身，`takeFee` 先扣 native 使 `after < initial`，
  `:44` **直接 `Panic(0x11)` 无符号下溢**，整笔（含 takeFee 出款）一起回滚。
- ⇒ 最终 calldata **必须 `isDirectTransfer = true`**。这是最容易踩的坑：
  看到 `Panic(0x11)` 会误判成"构造错误"，其实是参数语义问题。

---

## 5. 链与余额基线（决定打哪条链）

```json
"137": { "exec_native_wei": "56914929685886208752", "exec_native": "56.91492968588621",
         "exec_nonce": 3776,
         "diamond_native_wei": "2430291317202555037", "diamond_native": "2.430291317202555",
         "diamond_usdc": 0 }
```

- Polygon 是唯一「executor gas 充足 + diamond native 余额最大」的链；
- diamond `0xF708e11A7C94abdE8f6217B13e6fE39C8b9cC0a6` 的 native 余额就是单笔可动上限的参照
  （本例 2.43 MATIC，若按 0.2 MATIC 上限做受控验证 ≈ 8%）；
- `exec_nonce = 3776` 说明该 KMS 执行钱包是**在役热路径**，不是冷钱包。

---

## 6. 验证步骤（从只读到受控广播的递进顺序）

```bash
H='https://api.<domain>'
# ① 零代价定性：空 body 打一发，看是 400 还是 401/403
curl -sS --noproxy '*' -X POST "$H/v1/gasless/executeTx" -H 'Content-Type: application/json' -d '{}' -i
#    400 'Invalid source chain' ⇒ 无鉴权层（这就是准入面）；401/403 ⇒ 打错主机或被边缘拦

# ② 差分预演（全部 eth_call，不广播）：
#    a) 真实参数         → 记录 revert/成功
#    b) isDirectTransfer=false → 期望 Panic(0x11)（反证 a 的必要性）
#    c) integratorFeeAmount > 余额 → 期望合约侧余额不足 revert
#    d) callTo 换成无关合约 → 期望调用失败 revert
#    四组互相对照，才能排除"随便什么都 revert"的假结论

# ③ 库写权确认（只读方式先确认，别急着写）：
#    connectionStatus / usersInfo 取当前角色；确认对 mainnetDb.GaslessParams 有 insert/update
#    再写一条 canary（无资金语义的 txId）→ 回读 → 删除。★canary 不要用真实 calldata★

# ④ 受控广播（仅在明确授权下）：
#    小额、单笔、自建 recipient；核对 tx.from == KMS gasless-executor 地址
```

**判据（成立的最小集合）**：
1. 空 body 返回参数校验类 4xx，而非 401/403；
2. 库写权确实覆盖 `mainnetDb.GaslessParams`；
3. 写入的 `encodedData` 原样出现在链上 tx 的 `data` 里，`from` 为 KMS 执行地址。

---

## 7. 失败原因对照表

| 现象 | 根因 | 处理 |
|---|---|---|
| `400 Invalid source chain` | chainId 不在 `isValidSrcChainId(Services.SwapBridge)` 白名单 | 换白名单内链（本例 137 可） |
| `400 permit is required` | permit 对象整体缺失 | 补 permit 对象 |
| `400 EIP2612 permit requires permitData, deadline, and signature` | 三字段缺一 | 三个都要给，且 deadline 为未来时间 |
| `400 Invalid permit type` | 既没有 `permitData` 也没有 `batchPermitData` 键 | 二选一，键名拼写敏感 |
| `400 TxId is required` | txId 为空 | 自建全局唯一 txId |
| `417` + `Panic(0x11)` | `isDirectTransfer=false` + no-op swap 的无符号下溢 | 改 `isDirectTransfer=true` |
| `417` + `SlippageTooHigh` | `returnToAmount < _minToAmount` | 调 `minToAmount` 或换真实 swap 路径 |
| `417` + 余额/授权类 revert | `integratorFeeAmount/protocolFeeAmount` 超实际余额，或 permit 未生效 | 降费额，先走空 permit 路径验证链路 |
| 写库后仍 revert `tx params not found` | 写到 testnet 库 / 集合名大小写不对 | chainId=137 必须落 mainnetDb，集合名 `GaslessParams` |
| 全程 401/403 | 打到了别的服务或边缘改写 | 用 API 主机 + `--noproxy '*'`；先做 ① 定性 |

---

## 8. 复用价值（打任何"聚合器/中继器/代付器"都适用）

1. **先分清"入口零鉴权"和"能控制入口参数"**：
   入口零鉴权 + 参数来自库 ⇒ 真正门槛是**库写权限**；
   入口零鉴权 + 参数来自 body ⇒ 直接就是任意代发，可定 critical。
   本条是前者，所以定 **high** 并显式标注"链上未广播"。
2. **拿 `/v1/*` 路由表 grep 漏挂中间件的单行**是最快的定位法：
   `grep -nE "router\.(get|post|put|patch|delete)\('[^']+',\s*(validate|controller)\." src/app/*/router.ts`
3. **错误回显是免费的 oracle**：本例 400 逐字段点名、417 直出合约 revert 文本，
   可以完全替代盲打做逐字段差分。

---

## 9. 红线

- 不广播、不签名真实交易、不注资；未授权时全程 `eth_call`。
- 不打印私钥 / `MESSAGE_SIGN_PRIVATE_KEY` / Atlas DSN 原文，证据里一律 `<REDACTED>`。
- 写库只写无资金语义的 canary 并回收；**不要**用真实 calldata 试写。
- 报告必须写清"源码闭环 / 已广播到账"二选一，不能含混。

---

## 10. 溯源

- finding_id=3986 / task#233，`finding_checks.verdict=verified`、`findings.status=confirmed`。
- 工作树 `/root/artex/data/tasks/233/i125430/repos/DZapBackend`（HEAD 521e1422，2026-11-12 生产归档）；
  合约源码 `i125965/x/core-dev`；余额基线 `i143187/step1_balances.json`。
- 本轮 **0 发包 / 0 库连接 / 0 签名 / 0 广播**，全部为本地只读文件读取，故无 traffic_refs。
- 未完成项：未发 `eth_call` 四组差分、未连库验 `MAINNET_DATABASE_URL` 写角色、未调 `executeTx`（无 txHash、无实际到账）。
- 同族：kb#28992（后台会话纵深，第 6 节第 3 点为本条前身）、kb#28970（Atlas DSN 来源）、kb#29191（合约侧 takeFee 无上限）。