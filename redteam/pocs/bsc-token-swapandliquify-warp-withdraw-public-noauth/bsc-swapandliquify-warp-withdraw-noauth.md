# BSC 合约资金动作函数无权限（swapAndLiquify / withdraw）只读复现法

> 适用：目标方自研代币合约 + 配套 warp/分红合约。核心不是「有个函数叫 swapAndLiquify」，
> 而是**函数可见性为 public/external 且没有任何 onlyOwner / onlyRole / msg.sender 校验**，
> 且合约自身持有可被搬动的代币或 LP/USDT。

## 0. 前置准备

- 一条可用的 BSC 主网 RPC（`chainId=0x38`）。只读复现不需要私钥、账号、gas。
  - `eth_call` / `eth_getCode` / `eth_getBalance`：任意公共节点（publicnode）即可。
  - `debug_traceCall`：需要支持 debug 的节点（Nodereal bsc-mainnet、drpc 等）。
- 取到合约地址：从目标前端 bundle / 后端配置接口 / 链上部署者 EOA 的部署记录里拿。
- 取已验证源码：
  - Sourcify v2（chainId 56）按合约地址取；
  - 或 BscScan 的 verified source。
  - 关键看两点：函数签名是否 `public`/`external`，函数体/修饰符里有没有
    `onlyOwner`、`onlyRole(...)`、`require(msg.sender == ...)`。
  - 注意 owner 已 renounce（owner()=0x…dEaD）不等于函数有权限——要看函数本身。

## 1. 只读权限判定（eth_call，最关键一步）

用一个与目标毫无关系的地址作为 `from`（不要用 owner，也不要用 0x0）：

```bash
curl -sS --noproxy '*' https://<BSC_RPC> \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"eth_call","params":[{
        "from":"0x000000000000000000000000000000000000dEaD",
        "to":"<TOKEN_CONTRACT>",
        "data":"0xb29ad50a",
        "gas":"0x2faf080"
      },"latest"]}'
```

- `0xb29ad50a` = `swapAndLiquify()` 的 selector；配套分红合约的
  `withdraw()` selector 为 `0x3ccfd60b`。**不要盲抄，先用 ABI/keccak 自行算一遍**。
- 判据：
  - 返回 `{"result":"0x"}` 且无 revert → 该函数无权限门，任意地址可调用；
  - 返回 JSON-RPC error / revert / `execution reverted` → 有权限或有前置条件。
- 一定要给足 `gas`（如 `0x2faf080` ≈ 50M），否则部分节点估算失败会报错，容易误判为“有权限”。

## 2. 还原资金路径（debug_traceCall + callTracer）

```bash
curl -sS --noproxy '*' https://<BSC_RPC> \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"debug_traceCall","params":[{
        "from":"0x000000000000000000000000000000000000dEaD",
        "to":"<TOKEN_CONTRACT>",
        "data":"0xb29ad50a",
        "gas":"0x2faf080"
      },"latest",{"tracer":"callTracer"}]}'
```

看 `calls` 树里真实发生了什么，典型链路：

1. 代币合约 → Pancake Router `swapExactTokensForTokensSupportingFeeOnTransferTokens`
   - 把合约自持的全部代币打入 pair，`to` 指定为配套 warp 合约；
2. Router → pair `swap`，USDT 转给 warp 合约；
3. 代币合约 → warp 合约 `withdraw()`（`0x3ccfd60b`），warp 把本合约**全部** USDT
   `transfer` 给调用方（代币合约），`output=0x1` 即成功；
4. 代币合约再把其中一部分（样本为 1/3）转给团队/分红地址。

判据：第 3 步的 `USDT.transfer(warp, 全额)` 与第 4 步的 `transfer(team, x)` 都在
trace 里出现且 `output=0x1`，同时 **from（0x…dEaD）自身余额变化为 0** ——
说明调用者无收益、但资金被无许可搬动/清仓。

## 3. 量化影响（决定 severity）

```bash
# 合约自持代币
{"jsonrpc":"2.0","id":1,"method":"eth_call","params":[{
  "to":"<TOKEN_CONTRACT>",
  "data":"0x70a08231000000000000000000000000<TOKEN_CONTRACT_PADDED_32B>"
},"latest"]}
# 返回 32 字节 hex，按 decimals 换算
```

再用合约 ABI 调 `pair()` / pair 合约的 `getReserves()`（或直接读 pair 的 reserves），
按 `reserveUSDT / reserveToken` 折算美元价值：

- 价值 ≥ 可观金额 → 直接升级为「任意人可取走/可清仓」的资金面漏洞；
- 价值为 0 或尘埃级（且调用者零收益）→ 定 low，但要在报告里写清
  「一旦合约余额增加即升级」，这是同一个缺陷的触发条件变化，不是新漏洞。

## 4. 配套 warp/分红合约的 withdraw()

单独对 warp 合约也跑一遍第 1、2 步：

```json
{"from":"0x000000000000000000000000000000000000dEaD",
 "to":"<WARP_CONTRACT>","data":"0x3ccfd60b","gas":"0x2faf080"}
```

若当前 warp 合约 USDT 余额为 0：`eth_call` 仍可能返回 `0x`（函数无权限门），
`debug_traceCall` 会看到 `balanceOf=0` 与一笔 0 值 transfer。结论应写成
**「函数无权限，但当前无可取资产」**，不要直接写成「可提走资金」。

## 5. 阴性对照（防止把「静默 return」当成功）

- 同一个 `from` 调一个明确的 owner-only 函数（如 `transferOwnership`、`mint`）→ 必须 revert；
  若它也返回 `0x`，说明你的 `from`/`to`/selector 有误，先修工具再用。
- 若 `swapAndLiquify` 返回 `0x` 但 trace 中**没有任何 transfer**：
  多半是合约里的 `swapEnabled` / `swapThreshold` / `inSwap` 等前置条件未满足而静默 return，
  这属于「无权限但当前无法触发」，判据要降级，不能写成可清仓。
- 用不存在的 selector 打一次，确认节点/编码链路正常。

## 6. 失败常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| `execution reverted` / error | 函数确有 onlyOwner/角色校验，或 owner 未 renounce 且要求 owner | 读源码确认修饰符，别硬猜 |
| `method not found` / 不支持 | RPC 不支持 `debug_traceCall` | 换 Nodereal / drpc 等支持 debug 的节点 |
| `out of gas` / 估算失败 | `eth_call` 未给 gas 或给太少 | 显式 `"gas":"0x2faf080"` |
| `result=0x` 但 trace 无动作 | 业务前置条件未满足（未启用 swap、阈值未到、`inSwap` 重入保护） | 视为当前不可触发，降级为 context |
| from=0x0 被拒 | 节点不接受零地址作 from | 用 `0x…dEaD` 等普通地址 |

## 7. 定级口径

- **函数无权限 + 合约有余额 + trace 可见资金被搬走且调用者零收益**：
  是真实存在但价值取决于余额的缺陷，按实际可搬金额定级（尘埃级 → low）。
- **合约余额未来会增加（充值/手续费累积）**：在报告里注明「余额增长即升级为可被任意人取走」。
- 本方法全程 `eth_call` / `debug_traceCall` 只读，不广播交易，可安全重复验证。
