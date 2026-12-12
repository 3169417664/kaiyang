# biggerz share-code：匿名写 → 顺序码 → 匿名枚举读他人 betslip → 内容零校验伪造

## 攻击链三段
1. 匿名 POST `{}` 拿到一个码（201）。
2. 连发数次，观察码的**公共后缀**：实测 `?WKMSXBG`，即仅前 2 位变化、后 6 位固定 ⇒ 顺序码。
3. 固定后 6 位，穷举前 2 位（36×36=1296），按 body 长度 / 是否含 `"betType"` 判命中。

## 实测数据（task#124）
- 第 1 位穷举（`?WKMSXBG`，36 发，间隔 0.35s）：**8 命中**（1W/2W/CW/DW/EW/FW/GW/HW）
  - 1WKMSXBG → 200/1792B：stake=1000 CAD，combo 5 腿 betconstruct
  - 2WKMSXBG → 200/602B：stake=10000000000 USDT（1e10）
  - CWKMSXBG → 200/3035B：stake=225 CAD，combo 10 腿
- 第 2 位穷举（`X?KMSXBG`，36 发）：**10 命中**（X4/X5/X6/X7/XD/XE/XH/XP/XS/XU），最大 X5KMSXBG 4035B
- 存在性 oracle：不存在码 → 404/9B `Not Found`；无 code 参数 → 400/11B `Bad Request`
- 归属证明：`grep -rl "<code>" /root/artex/data/` 零命中 ⇒ 非本任务产物，属他人真实数据

## 内容零校验（伪造注入）
匿名 POST 任意 betslip（stake=999999999999、odds=999900）→ 201 → 匿名 GET 回读 200 且**原样返回**伪造值。服务端不做 stake 上限、odds 区间、matchId/marketId/specifier/outcomeId 四元组回查。

## 判层要点
- 响应头必看 `x-request-id` + `cache-control: private, no-store`，否则可能是 CF 边缘缓存伪造。
- 同族 `POST /v2/notifications/read`、`/v2/rates` 恒 401 `not_authenticated`（即使带有效 `_casino_session` 也 401）⇒ 用来把结论收敛为「单 handler 缺门」。
- 必须 `curl --noproxy '*'` 直连，走代理会假阴性。
- 每次创建返回**不同**码，无幂等去重——不要因为「码变了」误判失败。

## 边界（实测未成立）
读回对象零 `bet_id` / 零 `to_cashout` / 零 `balance` 字段；写入后 accounts/payments/bets 零差分。**不通向资金链**（上分/提现/调账/出款皆不可达）。前端 chunk 语义确认：`getShareBets` / `createShareBet` 只做 betslip DTO 序列化存取（`R.FZ` / `R.Aj` 映射），不经资金层。