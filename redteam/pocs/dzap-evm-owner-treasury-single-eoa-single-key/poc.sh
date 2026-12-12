# 只读 RPC 判定「特权 + 金库」是否收敛到单把 EOA

## 适用面
任何 EVM 上的聚合器 / 路由 / 金库类协议：
1) 读管理入口 `owner()`（或 admin()/governance()）；
2) 对每个管理地址 `eth_getCode`，返回 `0x` 即纯 EOA —— 「多签/时间锁保护」不存在，私钥单点即最高权限；
3) 读 `protocolFeeVault()` / `treasury()`，看是否与 owner 同一地址；
4) 查金库的真实代币余额 → 得出「单钥可动多少钱」的量级。

## 前置
- 任意公开 EVM RPC（本例 `https://ethereum-rpc.publicnode.com`），零账号、零签名、零广播
- 只读 `eth_call` / `eth_getCode` / `eth_getBalance` / ERC20 `balanceOf`
- 源码：Blockscout API v2（`https://eth.blockscout.com/api/v2/...`）或 Sourcify v2（免 key）

## 命令（全部只读，可直接复制）
```bash
RPC=https://ethereum-rpc.publicnode.com
call(){ curl -sS -H 'Content-Type: application/json' -d "$1" "$RPC"; }

# 1) owner() selector 0x8da5cb5b —— 两个合约是否同一 owner
call '{"jsonrpc":"2.0","id":1,"method":"eth_call","params":[{"to":"0xCE2541ce645A1B232fF2fead53dcD9f369E86bA4","data":"0x8da5cb5b"},"latest"]}'
call '{"jsonrpc":"2.0","id":1,"method":"eth_call","params":[{"to":"0xF708e11A7C94abdE8f6217B13e6fE39C8b9cC0a6","data":"0x8da5cb5b"},"latest"]}'
# → 均 0x00000000000000000000000045679cdf728abdcdfce0f03a8f1d22ba49babc72

# 2) 判 EOA：返回 0x 即无代码（非多签 / 非时间锁）
call '{"jsonrpc":"2.0","id":1,"method":"eth_getCode","params":["0x45679CDF728abdcdfce0F03A8f1D22BA49BAbC72","latest"]}'
# → "0x"

# 3) 金库地址（protocolFeeVault() 0xaf1af3b9）
call '{"jsonrpc":"2.0","id":1,"method":"eth_call","params":[{"to":"0xCE2541ce645A1B232fF2fead53dcD9f369E86bA4","data":"0xaf1af3b9"},"latest"]}'
# → 0x545044020FFa4611fb0f2B7edE12d13BecfCECA3（eth_getCode 同为 0x）

# 4) ERC20 balanceOf(address) 0x70a08231
call '{"jsonrpc":"2.0","id":1,"method":"eth_call","params":[{"to":"0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48","data":"0x70a08231000000000000000000000000545044020FFa4611fb0f2B7edE12d13BecfCECA3"},"latest"]}'
# → 0x…04dd07bd = 81612637 = 81.612637 USDC
```

## 本例结果（DZap，Ethereum mainnet，2026-11-12）
| 项 | 值 |
|---|---|
| ZapCore | 0xCE2541ce645A1B232fF2fead53dcD9f369E86bA4 |
| Router Diamond | 0xF708e11A7C94abdE8f6217B13e6fE39C8b9cC0a6 |
| owner（两者相同） | 0x45679CDF728abdcdfce0F03A8f1D22BA49BAbC72，eth_getCode = `0x`（EOA） |
| protocolFeeVault | 0x545044020FFa4611fb0f2B7edE12d13BecfCECA3，eth_getCode = `0x`（EOA） |
| 金库余额 | USDC 81.612637 / USDT 21.330405 / DAI 1.2737 / USDe 1.4580 / WETH 0.0003854 / 原生 0.1410 ETH |
| 合约自身 | router 仅 dust（USDC 5955、USDT 4440），ZapCore 全零 → 风险集中在钥匙 |

结论：单把热钱包私钥即可全取代币白名单与费率配置，并直接转走全部手续费沉淀。

## 判据 / 失败时的常见原因
- owner() 返回多签或 timelock 合约（getCode 非 `0x`）→ 单钥结论不成立，改判多签门限
- 金库余额为 0 → 只有权限风险，无「已沉淀资金」量级
- RPC 归档节点缺失 → 换 `latest` 标签或换 RPC
- selector 记错会 revert/空返回 → 用 4byte.directory + api.openchain.xyz 双查（私有 error 只在后者有记录）
- **不要广播任何交易**：本条只做只读取证