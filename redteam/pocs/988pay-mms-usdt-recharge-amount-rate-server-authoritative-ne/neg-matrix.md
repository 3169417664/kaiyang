# 结论
POST /api/v1/mms/front/usdt/recharge（经 /svc v3 ECDH 信封 + 会员 Bearer）的 uamount 与 amount 完全由服务端决定，客户端无法通过以下任一类输入制造资金增益：

| 输入 | 结果 |
|---|---|
| rate=1000（amount=163.11） | 200，回包 rate=6.64，amount=1083.05=163.11×6.64 → 客户端 rate 被丢弃 |
| rate 缺省 / null | 400 "汇率不能为空"（@NotNull） |
| rate=-6.6 | 400 jakarta.validation.constraints.Min.message |
| rate=0 | 通过 DTO 校验直达业务层（同样不参与计算） |
| rate="abc" | 400 Jackson BigDecimal 反序列化失败（强类型） |
| amount=-137.42 / -0.01 / 0 / 0.001 / 0.004 / "-163.13" | 400 jakarta.validation.constraints.Min.message（Bean Validation 前置） |
| amount=999999999999 / "1e19" / 99.99 / 200000.01 | 500 {"code":15055,"msg":"USDT充值范围【100～200000】"} |
| amount="137.42abc" / {"v":1} | 400 Jackson BigDecimal 反序列化失败（回显 USDTRechargeRequest["amount"]） |
| amount=[137.42] | 被 Jackson ACCEPT_SINGLE_VALUE_AS_ARRAY 转标量后进业务层（无增益） |
| amount="163.121" | 200 建单，uamount=163.121 原样落库，amount=round(163.121×6.64)=1083.12；但全局 15041 锁按 2 位归一，另账号提交 163.12 即被锁 → 分位桶不可绕 |
| 额外字段 uamount/payAmount/total/orderAmount/price/actualAmount/amountCNY/rateClient=1 或 999999 | 全被静默忽略，回包仍 uamount=163.13/amount=1083.18/rate=6.64 |

# 判据
- 回包 rate 恒等于 GET /api/v1/mms/front/usdt/recharge_rate 的 6.64，且 amount=uamount×rate 四舍五入 → 服务端重算。
- 负值/小值走 Bean Validation（jakarta Min 文案），范围值走业务 15055，类型错误走 Jackson 反序列化报错 → 三重前置，无绕过。
- 建单后 GET account/info balance=0.0、POST virtual/assets 988币=0.00，未支付未提现。

# 唯一可疑缝（待取得 watcher 实现复核）
3 位小数 uamount（如 163.121）被原样存储，而 15041/到账匹配按 2 位分位；若链上 watcher 以分位模糊匹配到账，则存在「同分位双单→资金误归属」的可能，但本轮无链上支付，无法证实。回检条件：取得入账/对账实现或可观测的小额真实到账事件。

# 环境备注
- 15041=全局按分金额占用锁；15054=账号级未支付充值 60 分钟窗口锁；二者是环境状态不是校验失败。
- 该站会员 token 长时效可用（跨 1 小时仍 200），注册需真实浏览器+滑块（10011 风控），登录态号后续可作为测试床复用。