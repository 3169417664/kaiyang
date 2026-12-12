# EVM 升级型合约「特权面是否单点」只读审计

> 只读：`eth_call` / `eth_getCode` / `eth_getStorageAt`，不需要私钥、不发交易。
> 结论必须区分「权限门禁缺失（可打）」与「权限完备但单点集中（潜在）」——后者不写实锤。

## 0. 判定顺序
1. 取每个 proxy 的 EIP-1967 槽：admin / implementation。
2. `ProxyAdmin.owner()`。
3. 各合约 `hasRole(DEFAULT_ADMIN_ROLE, 候选)` / `getRoleAdmin(role)`。
4. `eth_getCode(候选)`：`0x` = EOA；非空则继续判 `.getOwners()`(Safe, `0xa0e67e2b`) / `.minDelay()`(Timelock) / 治理合约。
5. 阴性对照：同 `data` 由 `0x…dEaD` 与特权地址各 `eth_call` 一次。
6. 穷举其它特权位：业务合约的 `RECEIVEWALLET/owner()/admin()`、实现合约 `owner()`、mock token 的 `mint/owner`。

## 1. 关键常量（OpenZeppelin）
```
EIP-1967 admin slot         0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103
EIP-1967 impl slot          0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc
owner()                     0x8da5cb5b
getOwners() (Gnosis Safe)   0xa0e67e2b
hasRole(bytes32,address)    0x91d14854
getRoleAdmin(bytes32)       0x248a9ca3
DEFAULT_ADMIN_ROLE          0x00…00
ProxyAdmin.upgrade          0x99a88ec4
ProxyAdmin.upgradeAndCall   0x9623609d
ProxyAdmin.changeProxyAdmin 0x7eff275e
ProxyAdmin.transferOwnership 0xf2fde38b
```
ABI 未知时先用 openchain.xyz（或 4byte）反查 selector，或从目标 dev 前端 bundle 的 ABI JSON 里取；不要手写猜编码。

## 2. 实测样例（BSC 主网，dev 环境）
| 探针 | 结果 |
|---|---|
| `eth_call` S.adminSetFOMODayRate from `0x…dEaD` | revert `0x225b3796`（CONFIG_MANAGER + DEFAULT_ADMIN_ROLE 双缺失的自定义错误） |
| 同上 from `0x561f6b60…5990` | `0x`（成功试算） |
| `eth_getCode(0x561f6b60…5990)` | `0x` → **纯 EOA** |
| `ProxyAdmin(0xa09916b8…4804).owner()` | `0x…561f6b601ce90eea315d744a5a437aa804fa5990` |
| `grantRole(0x0, 0x561f…)` from `0x…dEaD` | revert `AccessControl: account …dead is missing role 0x00…00`；from `0x561f…` → `0x` |
| `upgrade/upgradeAndCall/transferOwnership/changeProxyAdmin` from `0x…dEaD` | `Ownable: caller is not the owner` |
| mock USDT `name/symbol/decimals/totalSupply` | `TESDT` / 18 / 供应量几乎全部由该 EOA 持有（A、S 两个合约余额均为 0） |
| mock USDT `mint(address,uint256)`、`owner()` | revert（阴性对照：无任意增发入口） |

结论口径：门禁本身**完备**（非预期地址全部 revert），但 ProxyAdmin 升级权 + 两合约 DEFAULT_ADMIN_ROLE + 收款地址 + 代币供应量**同属一个无代码 EOA**，无多签、无时间锁、无治理合约 → 单点控制；dev 链且合约内余额为 0，实际资金影响为零 → low，写「潜在」。

## 3. 探针脚本
```python
#!/usr/bin/env python3
"""只读批量 eth_call/eth_getCode/eth_getStorageAt。python3 chain_privilege_audit.py probes.json"""
import json, sys, time, urllib.request

EPS = ["https://bsc-rpc.publicnode.com", "https://bsc.drpc.org",
       "https://1rpc.io/bnb", "https://bsc-mainnet.public.blastapi.io"]
DEAD = "0x000000000000000000000000000000000000dEaD"
ADMIN_SLOT = "0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103"

def batch(items):
    reqs = []
    for i, it in enumerate(items):
        m = it.get("method", "eth_call")
        if m == "eth_call":
            params = [{"from": it.get("from", DEAD), "to": it["to"], "data": it["data"]}, "latest"]
        elif m == "eth_getCode":
            params = [it["to"], "latest"]
        else:  # eth_getStorageAt
            params = [it["to"], ADMIN_SLOT, "latest"]
        reqs.append({"jsonrpc": "2.0", "id": i, "method": m, "params": params})
    body = json.dumps(reqs).encode()
    for ep in EPS:
        try:
            r = urllib.request.Request(ep, data=body, headers={"Content-Type": "application/json",
                "User-Agent": "Mozilla/5.0"})
            with urllib.request.urlopen(r, timeout=30) as fh:
                js = json.loads(fh.read().decode("utf-8", "replace"))
            if isinstance(js, list):
                return ep, js
        except Exception as e:
            print("EP fail", ep, e, file=sys.stderr); time.sleep(1)
    return None, None

if __name__ == "__main__":
    items = json.load(open(sys.argv[1]))
    ep, js = batch(items)
    print("EP", ep)
    for r in sorted(js or [], key=lambda x: x.get("id", 0)):
        it = items[r["id"]]
        print(it.get("tag"), "|", r.get("result") or r.get("error"))
```
判读：`result == "0x"` 且 `from` 是特权地址 → 该写函数对该地址放行；`error.data == 0x225b3796` 之类自定义错误 → 门禁在；`Ownable: caller is not the owner` → Ownable 门禁生效。

## 4. 失败/误判常见原因
- 公共 RPC 对批量请求限流或返回 dict 错误（脚本已做端点 failover）；`eth_call` 有状态差异时换 `latest` 重发。
- **`eth_call` 成功 ≠ 可以上链**：只是试算，没有私钥/余额无法广播；报告里必须写「仅模拟」。
- 不同 proxy 的 admin 可能不是同一个：分别取 EIP-1967 admin 槽，不要假设共享。
- `owner()` 返回非空地址不等于多签：必须 `eth_getCode` 看是不是合约，再按 Safe/Timelock selector 验证。
- 只测 `owner()` 会漏掉 AccessControl 体系的 `DEFAULT_ADMIN_ROLE`，两套都测。
- 实现合约（通过 impl 槽 / `implementation()` 取到的地址）自己的 `owner()` 也要测——代理管理权与实现合约所有权常常是两个人。
