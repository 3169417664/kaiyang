# gasless executeSwap：takeFee 无上限

## 与 kb#28720 的区别（先看这段，别重复劳动）
- kb#28720：SwapFacetV2（0x2d69dd36…）的 **平台 fee 签名域**不覆盖
  `InputToken.amount / SwapData.recipient / fromAmount / minToAmount` —— 篡改金额验签仍过。
- 本条：**gasless facet（0xc3584c31…）** 的 `executeSwap` 里 `takeFee` 既无上限、
  也不在 SignedFeeData 的覆盖范围内；配合 `InputToken.amount=0` 时，
  扣费来源回落到 diamond 自身的余额。

## 关键参数与判据
```python
facet = w3.eth.call({"to": DIAMOND, "data": encode("facetAddress(bytes4)", 0x0d2eedd4)})
# -> 0xc3584c31...   （0x2d69dd36... 是 swap facet，不是这条）
```
- fee 签名 typehash 用 `dataHash`（不是 `adapterDataHash`）。
- `InputToken.amount = 0`，`takeFee` 从池子余额量级往上放大。
- 仿真只看 revert 码：
  - `0xe3544571` = SigDeadlineExpired ⇒ paused 门禁已过（这是**正向**信号，换 deadline 重算）
  - 其它 revert ⇒ 逐个字段回退定位

## 影响
diamond 自身池子的余额是唯一上限；一旦有可用的 fee 签名，攻击者可用极小额输入换出
全额 takeFee。定级 high（未实际广播，按只读仿真定级）。

## 纪律
全程 `eth_call`，不签名广播、不触碰第三方资金；报告中注明「仿真结论，未上链」。