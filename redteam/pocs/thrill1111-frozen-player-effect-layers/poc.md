# thrill1111 frozen_player 冻结作用层差分（2026-11-14 i2840 实测，#2837 挂起问题闭环）

## 触发条件
零余额新号按 KB 5187 配方（建 USD 钱包 → KYC L1 自报 201 → POST /fiat/v1/players/self/withdrawals init 201）落单后 79s 内触发全局冻结。

## 三层实测时间线（T0=init 201 时刻）
| T+ | 动作 | 结果 |
|---|---|---|
| +3s/+7s | GET /v1/wallets、GET /v1/transactions/withdrawals（原 JWT） | 200 / 200（冻结前基线） |
| +79s | POST /v2/auth/login | 403 {"errorCode":"frozen_player"} 无 Set-Cookie（登录层冻结激活，原 JWT 未换发） |
| +82s | GET /v1/wallets（同一原 JWT） | **200 全量 25 钱包** |
| +86s | GET /v1/transactions/withdrawals | 200 |
| +89s | POST /fiat/v1/players/self/withdrawals init#2 | **201 落单成功**（登录已 frozen，出款单层照常受理） |
| +302s | GET /v1/wallets、GET /fiat/v1/players/self/withdrawals（同一原 JWT） | 403 {"errorCode":"invalid_user_error","message":"User with current JWT not valid"} ×2 |

## 结论
- frozen_player 冻结分两层生效：登录层【立即】（≤79s）；API 会话层【异步吊销】，吊销落在 T+89s~T+302s 之间。
- 宽限窗内冻结账号的原 JWT 保持全量 API 能力，包括继续落出款 init 单——出款单层不受风控拦截。
- 登录层信封=frozen_player；API 层死信封=invalid_user_error（两个不同判定路径）。
- 2662 confirm 窗设计值：Praxis OTP confirm 必须在 init 落单后 ~90s 内完成（保守上界；实证活窗≥89s、死窗≤302s）。confirm 窗口不受限的假设被证伪。

## 附带
- /v1/transactions/withdrawals 不显示 fiat init 单（冻结前后两查均空 transactions:[]）——fiat 单据只在 /fiat/v1/players/self/withdrawals 族端点。
- frozen 账号走 forgot→login/link 混淆链（KB 5186/#2826）能否恢复登录：未测（mailbox 基建不可用），locked≠frozen，留给 #2828 线合并。
- JWT 不绑定 visitor-id/会话：原 JWT 在全新 session（新 visitor cookie）+纯 Bearer 下行为一致（#2829 哨兵先例一致）。

证伪条件：若冻结改为同步吊销 API 会话，或 invalid_user_error 被证实为非冻结态的其他会话失效原因，本矩阵需更新。原文：/opt/artex/data/tasks/21/i2840/frozen_probe_log.jsonl