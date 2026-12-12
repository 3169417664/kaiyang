# DZap WalletManager validator 白名单只有两把、quorum=2 → 单方即可凑满 quorum

## 前置
- python3 + eth_utils / eth_abi / eth_keys（离线 ecrecover 与 ABI 编码）。
- 直连 Base 公共 RPC（base.org / base-rpc.publicnode.com）；`urllib ProxyHandler({})` 或 `curl --noproxy '*'`。
- 只读：全部走 `eth_call`，不广播、不注资、不碰第三方资金。
- 已知素材：官方脚本包里的 `config/globalVarConfig.ts` 明文清单 + 若干真实 65B 签名样本（bridge/refund）。

## 0) 零发包：官方明文清单
```ts
// config/globalVarConfig.ts
walletManager: {
  validators: [
    '0x3DdB7b17ced0ADC4AC8DC8e40C3917421f165B4F',
    '0xAdbf686D9dea04eD642DB6Faac3705DC1284ab05'
  ],
  quorum: 2
}
// config/deployments/deployment.ts 里 walletManager = 0x055429E4bf607818d2a61e0dcfac4bBd7e0BfeC0
```

## 1) 密码学独立互证出签身份（0 发包）
对 5 份真实 65B 样本跑 48 种 ecrecover 变体，唯一跨样本稳定者：
- v1_bridge_n1 / v1_bridge_n2 / v1_refund_n1 → 0x3DdB7b17ced0ADC4AC8DC8e40C3917421f165B4F
- v2_bridge_n1 / v2_bridge_n2 → 0xAdbf686D9dea04eD642DB6Faac3705DC1284ab05

⇒ 明文清单与真实签名者一致，两把地址就是全部出签方。

## 2) 链上读 _validators / quorum（块高 56798270）
```bash
RPC=https://mainnet.base.org
MGR=0x055429E4bf607818d2a61e0dcfac4bBd7e0BfeC0
# quorum()                       selector 0x1703a018
# isValidatorWhitelisted(address) selector 0xa168a11d + 32B pad(addr)
curl -s --noproxy '*' -X POST $RPC -H 'Content-Type: application/json' -d '{
 "jsonrpc":"2.0","id":1,"method":"eth_call",
 "params":[{"to":"'$MGR'","data":"0x1703a018"},"latest"]}'
```
实测结果：
| 查询 | 结果 |
|---|---|
| `quorum()` | `0x…02` = 2 |
| `isValidatorWhitelisted(0x3DdB…B4F)` | TRUE |
| `isValidatorWhitelisted(0xAdbf…ab05)` | TRUE |
| `isValidatorWhitelisted(0x000…000)` | FALSE（阴性） |
| `isValidatorWhitelisted(0xa50F9DC8…d0f2Ea)`（oldValidator） | FALSE（阴性） |

⇒ 当前生效白名单**恰好**只有这两把，且互异；`quorum = 2 = MIN_QUORUM`。

## 3) 决定性 eth_call：两份真实签名凑满 quorum
```python
data = selector_verify + abi.encode(
    bytes,        # 0x02 || sig_v1(65B) || sig_v2(65B)  => 131B
    bytes32       # digest 0x0df6ae7733ba2b9fc875173e68a72e558157fe63a2d25bd5773a374b0ef6db42
)
```
离线先确认 `recover(sig_v1) = 0x3DdB…`、`recover(sig_v2) = 0xAdbf…` 且 `distinct=True`。
eth_call → `{"result":"0x"}`（**不 revert**）⇒ 链上 `verify()` 通过。

## 4) 阴性对照：sigsCount=1 必 revert
```python
data = verify(0x01 || sig_v1, same_digest)
```
→ `{"error":{"code":3,"message":"execution reverted","data":"0xaa26a693"}}`
`QuorumNotReached() = 0xaa26a693` ⇒ 排除「无条件成功」。

## 判据
- `quorum==2` 且 `_validators` 只有两把地址、两把都 `isValidatorWhitelisted=true`、`verify(2 sigs)` 通过、`verify(1 sig)` revert `0xaa26a693`。
- 四条同时成立 ⇒ 「需 ≥2 个互异白名单 validator」这最后一道闸门被穿透：同一验证者驱动 v1/v2 两个 validator 服务各签一次即可产出链上可消费的 quorum 签名。

## 剩余执行路径（未取证，仅结构判断）
- executor 侧错位二段式通道：kms relayer 在 `DZapExecutor` 表 TRUE、在 `mgr` 表 FALSE；sender 须固定 `0xFA6856B1…b3Ae`。
- 本轮到此为止：未构造真实 tx、未广播、未注资。

## 常见失败原因
1. ecrecover 变体选错（v 值 / EIP-191 前缀 / 是否 keccak 原文）→ 恢复出零地址或乱码，误判「签名不是这两把」。
2. 用 `latest` 与历史块混查：白名单会随升级变化，务必同块高取证（本例 56798270）。
3. ABI 编码错：signatures 必须 `bytes`（带长度前缀），不是原始拼接；sigsCount 是首字节。
4. 走代理：Base RPC 会被改写 → revert 码读不出来，误判无 oracle。
5. 拿 `oldValidator` 当白名单：实测 FALSE，勿混淆。

## 与既有 DZap 条目的区别
- kb#28972 / kb#29123：validator 出签服务的**服务间鉴权**可伪造（HTTP 层）。
- kb#28979：`.env` 泄露 DZAP_EXECUTOR_PRIVATE_KEY。
- 本条：**链上层** — WalletManager 白名单人口学缺口（只有 2 把、quorum=2），并用 eth_call 双向证明 quorum 可被单方凑满。三者互补，不重复。