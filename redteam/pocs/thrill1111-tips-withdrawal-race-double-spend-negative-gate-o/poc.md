# thrill1111（Paradym 白标）tips / 提现 并发双花阴性 + 确认步闸门顺序与单据消费语义

## 结论（一句话）
零余额前置条件下，tips 确认步与 crypto 提现创建步的并发竞态**无法双花**：余额既不变负也无增殖。但确认入口**确实无互斥**（check-then-delete 在完整校验之后），扣款侧原子性因零余额无法证伪——这是「结构上留着窗口、当前前置条件下观测不到」的阴性，不是「绝无竞态」。

## 前置条件
1. 存活玩家 JWT（POST /v2/auth/login 得 Set-Cookie token=JWT，或用 Bearer）。
2. 经过 Fastly：curl_cffi `impersonate=chrome131`，先 GET https://thrill1111.com/ 收 thrill-visitor-id 同会话预热，`trust_env=False`；顺序步间隔 ≥3.3s，burst 间隔 ≥4s。
3. 收款人必须是健康/活跃用户；新注册号会在分钟级被 frozen_player 风控冻结，报 not_accepted_players。
4. 零余额即可复现全部闸门行为（这是本实验的局限，也是复现门槛极低的原因）。

## 链路与可并发面
| 侧 | 入口 | 余额闸门位置 | 是否可并发挂单 |
|---|---|---|---|
| tips | POST /transfer/v1/players/self/tips 创建 → POST /transfer/v2/players/self/tips/{id} 确认 | 确认步 | 是（创建步无余额校验，可无限挂同额单） |
| crypto 提现 | POST /api/v1/withdrawals | **创建步即校验** | 否（无「挂单等确认」阶段，无竞态面） |
| fiat 提现 | POST /fiat/v1/players/self/withdrawals | 创建步 | 否（OTP+KYC+wallet 三墙，见 KB thrill1111-fiat-*） |
| vault | POST /v2/wallets/vault/withdrawal/initiation → confirmation | 确认步 | 409 insufficient_balance + 状态一次性消耗（KB 已证否） |

## 确认步闸门顺序（实测）
`收款人健康度(not_accepted_players)` → `余额(insufficient_funds)` → `OTP(otp_validation_failed，仅当请求带 otp 字段)`

- 收款人 frozen/新注册 → 400 `{"errorCode":"not_accepted_players","message":"Tips doesn't have accepted players"}`，随后单据被删除，复确认 404 `tip_not_found`。
- 收款人活跃 → 400 `{"errorCode":"insufficient_funds","message":"For transfer, where balance less then amount account type should be CORE or EXTERNAL. Provided account type: PLAYER"}`（文案泄露内部账户类型语义，PLAYER 不可透支）。
- 注：KB #7179 记录过「带 otp 走 OTP 分支」；若带合法 otp 后仍到余额闸门，说明余额校验在 OTP 之后/并列，两者组合判据以「not_accepted_players 永远在最前」为硬约束。

## 复现步骤

### A. 挂单（零余额可挂任意同额单）
```
POST /transfer/v1/players/self/tips
{"cryptoAmount":{"value":"1000000","decimals":6,"currency":"USDT"},"players":["<收款username>"]}
→ 201 {"id":"<tip-id>","players":[{"status":"CREATED","username":"..."}],"status":"CREATED"}
```

### B. 同 id ×4 并发确认（Barrier 对齐）
```
4 线程同时 POST /transfer/v2/players/self/tips/<tip-id>  body {}
实测：1×400 insufficient_funds + 3×404 {"errorCode":"tip_not_found"}
```
判读：首个请求走完校验后**原子性消费/删除单据**，兄弟请求 404 扑空 → 本 burst 无双重处理。

对照 X5 burst（收款人 not_accepted_players 路径）：4 路**全部**进入完整校验后才删单 → 说明
**确认入口无互斥，check-delete 在校验之后，与并发读之间存在非确定性 TOCTOU 窗口**；
只是零余额下没有任何一条能过资金闸门，扣款侧原子性无从证伪。

### C. crypto 提现并发创建
```
2 线程并发 POST /api/v1/withdrawals
{"idempotencyKey":"<uuid>","address":"<addr>","amount":{"value":"1000000","decimals":6,"currency":"USDT"},
 "fiatCurrency":"USD","currency":"USDT","network":"TRON"}
实测：同 key ×2 与不同 key ×2 均 406 {"errorCode":"invalid_account_balance_error","message":"Account balance is not valid"}（4/4）
```
判读：余额闸门在创建步即生效且并发下成立，提现侧无可挂单竞态面。

### D. 余额回读（判据）
```
GET /v1/wallets?fiatCurrency=USD   → 7 轮实验后全部 balance:"0E-18"，无变负、无增殖
```

## 判据
- 竞态成立：并发后余额变负、或单据被处理多次、或余额凭空增加。
- 本次结果：全部阴性；且 3 轮 post-burst 余额恒 0E-18。

## 失败/常见坑
1. 新注册收款号 → not_accepted_players（平台分钟级 frozen_player 风控，本身也是一条情报：新号作为收款人不可用）。
2. 未预热 Fastly → 挑战失败拿不到业务层响应。
3. 同一 tip id 只能确认一次，第二次必 404，别把 404 误读成接口异常。
4. 零余额环境**无法**排除扣款侧竞态：要真正证伪/证实，需先有非零余额（充值/入金/拿到有余额账号），再用 N 路并发同额确认看余额是否变负。
5. 提现侧不要去挂单后并发确认——创建步就把余额判掉，没有挂单阶段。

## 与既有条目的关系
- 挂单侧：KB thrill1111-tips-create-no-balance-precheck-unlimited-pending（创建步无余额预校验）。
- 闸门账户类型线：KB thrill1111-tips-结算闸门-core-external-账户类型绕过线全面证否（本条补充「顺序中的收款人健康度前置闸门」与并发行为）。
- 零余额抬升全证否：KB paradym-白标钱包零余额抬升路线全证否（vault deposit/lock/withdrawal + tips + onramper）。