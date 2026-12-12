## 出款风控模型全量还原（三线）
1. 加密线预检：POST /v1/withdrawals/verify {idempotencyKey,address,amount{value,decimals,currency},fiatCurrency,currency,network} → 200 {allowed,denialReasons[],cryptoFee,fiatPayout,...}。denialReasons 三元组 INSUFFICIENT_FUNDS/TOO_LOW_AMOUNT/INVALID_ADDRESS 可用于无余额二分出限额与地址校验规则（不产生转账，只读预检）。
2. 实测数值：min 出款 3 USDT（2 拒 3 过）；fee 固定 0.5；单笔无业务上限拒绝（≤1e12 参数层）；address=base58check 格式校验。
3. vault 线双闸：initiation 零余额 200（无预校验）→ confirmation 先余额(409)后 otp(400 invalid_otp)。入金 deposit 反而在创建步 409。法币线 otp=前端硬编码 000000 直传（摆设）；vault 线 otp 服务端真校验。
4. 账本时点：init 201 + confirm 200 的单不进 /v1/transactions/withdrawals 与 /fiat/.../transactions/searches——PSP(cashier) 内实际提交回调后才入账本。玩家侧对账列表为空 ≠ 无挂单。
5. cashier 会话：HTML 内嵌 window.CASHIER_CONFIG {authToken=URL长token原样, apiDomain}；GraphQL=/graphql（Apollo introspection off）；查询为 APQ/懒加载 chunk，盲调 Get_initial_data_panoramic 报 Cannot query field（查询名非该形态，需页面运行时抓包）。

## 复用判据
- 拿到 verify 200 + denialReasons 即可无痕还原任意赌盘平台出款限额/费用/地址规则。
- initiation 200 + confirmation 409/400 的顺序差 = 「先余额后 otp」判定法。