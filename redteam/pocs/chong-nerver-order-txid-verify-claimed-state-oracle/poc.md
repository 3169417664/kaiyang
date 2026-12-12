# 充值单 txid-verify「交易哈希认领状态」跨用户预言机

## 适用前提
- 目标为自研代充/充值平台，存在 USDT（TRC20）充值单与 `POST /api/orders/{order_id}/txid-verify`。
- 任意能自助注册的账号即可（无需管理员、无需余额）。
- 任意 TRC20 txid：链上公开数据，可从 trongrid 等浏览器按钱包地址拉全部转入。

## 前置（缺一不可）
1. 登录后的会话 Cookie：`auth_token=<session>`（自助注册即可）。
2. 一张**自己创建**的 USDT 充值单：
   - `POST /api/orders/recharge`
   - `{"amount":1000,"payment_method":"usdt_trcontrol channel0"}`
   - `amount` 取 1..2000 的整数；响应含 `data.order.id` 与 `data.payment.crypto_amount`。
   - 实测 `crypto_amount = round(amount*0.145015, 2)`（1000 → 145.02），可先用它自证订单参数被服务端正确接受。
3. 订单必须仍是 `PENDING`。

## 请求
```http
POST /api/orders/{order_id}/txid-verify HTTP/1.1
Host: <target>
Cookie: auth_token=<session>
Content-Type: application/json

{"txid":"<64位hex，TRC20 交易哈希>"}
```

## 判据（二元、互斥）
| 响应 | 含义 |
|---|---|
| HTTP 400 `{"code":50004,"message":"该交易哈希已关联到其他订单"}` | 该 txid **已被平台内其他用户订单绑定**（认领=YES） |
| 业务码 `TX_TOO_OLD`（或 `AUTO_REJECTED`） | 该 txid **从未被任何人认领**（认领=NO） |

关键点：服务端**先校验交易时间、后校验金额/归属**。因此一笔很老的 txid 即使金额与当前订单完全不匹配，也会先落到 `TX_TOO_OLD`，而不会返回 `AMOUNT_MISMATCH`。这使判据不受订单金额影响，形成干净的 0/1 通道。

## 复现步骤
1. 注册/登录，保存 `auth_token`。
2. 建充值单，记录 `order.id` 与 `crypto_amount`。
3. 对每笔待判 txid 发一次 `txid-verify`，只记录 HTTP 状态 + `code` + `message`。
4. 汇总：`50004` → 已认领；`TX_TOO_OLD`/`AUTO_REJECTED` → 未认领。
5. 抽样复测确认可重复：失败校验不写全局去重表，同一 txid 可反复查询且不被消耗。

## 常见失败原因
- 用了别人的订单或非本账号订单：会先撞归属/状态校验，拿不到干净判据。
- `payment_method` 与实际支付网络不一致（如写 `usdt_trc20` 而非站方枚举 `usdt_trcontrol channel0`）：通常 400 参数错误。
- 订单已取消/已完成：直接返回状态错误，需新建 PENDING 单。
- 走了会改写响应的代理：造成假阴性，必须 `curl --noproxy '*'` 直连。
- 新上链 txid 可能尚未被站点监听任务落库，短时间窗口内结果不稳定；判定「未认领」建议用有足够确认数的老 txid。

## 影响边界
- 只泄露「某 txid 是否被站内某个订单绑定」，不返回订单号、用户或金额。
- 可对任意钱包的全部历史转入逐笔批量判定，推断平台充值量、识别未被认领的转入（进而尝试抢注），并构成对他人订单支付状态的访问控制侧信道。
- 不构成账户接管，不直接可写；按 low 记录。