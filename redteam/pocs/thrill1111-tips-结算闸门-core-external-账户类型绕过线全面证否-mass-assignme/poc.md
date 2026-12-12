# thrill1111 tips 结算闸门「账户类型 CORE/EXTERNAL 绕过」假设全面证否（mass assignment + 金额判定反转）

## 背景
finding #2770 实证 tips 确认步闸门文案：「For transfer, where balance less then amount account type should be CORE or EXTERNAL. Provided account type: PLAYER」，推断式 = if(balance<amount) require(accountType∈{CORE,EXTERNAL})。若普通玩家可影响账户类型或余额判定方向即可免余额越过结算闸门。本条目用 46 发低频(≥3.3s)实测把三条路线全部证否（2026-11-14，自号 probesr7uahzk + 新注册收款号，原文落 /opt/artex/data/tasks/21/i2813/run1/2/3.jsonl）。

## ① 账户类型字段出现面还原（读面阴性）
- 前端 292 个 JS chunk（含 transfer 契约 DQEEs9Ho.js）grep CORE|EXTERNAL|accountType|account_type|accountTypeCode 全部零命中——账户类型是纯服务端概念，前端契约（创建 payload=cryptoAmount+players；确认 payload={otp,chatMessage}）不含该字段。
- GET /v1/wallets 钱包对象字段 = balance/cryptoBalance/fiatBalance/currency/decimals/id/publicId/state/visible，无 accountType。
- GET /v1/transactions/self → 404 No static resource（不存在）；/v1/transactions/withdrawals 空账号无样本。
- tip 单据存储对象（GET /transfer/v1/players/self/tips/{id}）= cryptoAmount/cryptoTotalAmount/id/players[{status,username}]/status，无 accountType 字段。

## ② mass assignment 矩阵（全被 Jackson 静默忽略）
创建步 POST /transfer/v1/players/self/tips（0 余额发送方→自号收款人，全部 201 但注入字段不进 DTO）：
- body 追加 "accountType":"CORE" → 201，单据对象与正常单无差异
- body 追加 accountType/accountTypeCode/type/senderAccountType/account_type 五字段变体 → 201 同上
确认步 POST /transfer/v2/players/self/tips/{id}（每单只确认一次，注入单 vs 正常单差分）：
- 正常单 {} → 400 insufficient_funds（Provided account type: PLAYER）【基线复现】
- CORE 注入单 {"accountType":"CORE"} → 400 insufficient_funds 文案一字不差 —— 账户类型取自服务端玩家档案，请求体字段被无视
- MULTI 注入单 {"otp":"000000","accountType":"CORE"} → 400 otp_validation_failed（与正常单带 otp 行为一致，无差分）
- 确认体带 cryptoAmount 覆盖金额 → 400 insufficient_funds（金额创建步定死，确认步不可改）
出款面 POST /api/v1/withdrawals：基线 406 invalid_account_balance_error；追加 accountType / type+account_type+accountTypeCode 变体 → 406 同文案零差分。
fiat init POST /fiat/v1/players/self/withdrawals {"amount":100,"currency":"USD","accountType":"CORE"} → 201（零余额照样发单，复证 #2743，字段无视）。

## ③ 金额判定反转（全部被 Bean Validation 前置拦截）
- 负数金额（tips 与 withdrawals 双端）→ 400 method_argument_not_valid：cryptoAmount.value/amount.value must match "^[0-9]*$" —— DTO @Pattern 硬拦，balance<amount 方向无法反转
- 金额 0 → 400 tips_min_amount（业务层）
- 超 12 位整数 → 400 "numeric value out of bounds (<12 digits>.<18 digits> expected)"（泄露 DTO BigDecimal 精度：≤12位整数.≤18位小数，即单笔名义上限 999999999999.999999999999999999 USDT）
- decimals 量纲由客户端声明全权解释（新形态）：decimals=0 + value=1000000 → 服务端按整币解释=1,000,000 USDT（回显 value=1e24/decimals18），201 挂单成功；decimals=6 → 1 USDT。只放大名义金额，不改变 balance(0)<amount 判定方向；该巨额单确认步同样 insufficient_funds → NOT_ENOUGH_MONEY 终结。

## 闸门顺序判明（修正旧记录）
确认步行为由请求体 otp 字段【存在性】决定分支：带 otp → 先验 OTP（错 → otp_validation_failed，根本不查余额）；不带 otp → 直接余额/账户类型闸门（insufficient_funds）。旧 KB #5791 记录的「闸门顺序：余额→OTP」应修正为「otp 存在性分支」。即使有合法 OTP 过第一道，余额闸门仍会拦（账户类型 PLAYER 不可变）。

## 结论
CORE/EXTERNAL 账户类型只能来自服务端内部档案（内部/商户账户），普通玩家注册与交互面（前端契约、钱包对象、单据对象、创建/确认/出款请求体）无任何读写端点；mass assignment 全矩阵阴性、金额反转全被前置校验拦截。玩家侧 tips 结算闸门线closed，与 KB #5783 缺口②对账完毕。

## 证伪条件
若未来发现任何端点回显或接受 accountType（商户后台/白标 admin API/新版本接口），或服务端改为信任请求体账户类型，则本证否作废，该线立即复活且优先级高（与 2661 商户凭据目标耦合：拿下商户侧会话=天然 CORE/EXTERNAL 账户）。