# swapnivo.org POST /api/transactions 批量赋值：普通用户可写 paymentAmount / adminNotes / adminHidden

## 原理与影响
POST /api/transactions（礼品卡回收交易创建）对请求体未做字段白名单：普通用户（isAdmin=false）可写入本应仅管理端可控的三个字段并真实落库：
- `paymentAmount`：结算/出金金额。前端 bundle 显示 PATCH /api/admin/transactions/{id} 写的就是同一字段，管理员编辑弹窗会带出库中该值 → 可预置任意结算金额（出金链路金额篡改）。
- `adminNotes`：管理员备注 → 可伪造管理员批注。
- `adminHidden`：管理员隐藏标记，与 /api/admin/clear-data 的隐藏机制同字段（该接口响应含 hiddenCount，并提示 admin view cannot be restored）→ true 可使交易退出管理员视图（推断：未取得 admin 会话直接验证管理端过滤行为）。

对照（防误判）：`status` / `paymentStatus` / `validationStatus` 提交 "completed"/"paid"/"valid" 均被服务端忽略、保持 pending —— 服务端只保护状态类字段，不能借此直接自审批。

## 前置条件
1. 普通注册账号：POST /api/signup {"email","password","firstName","lastName"}（不带 isAdmin 或 false）→ HTTP 200，响应即 isAdmin=false 且 emailVerified=true（注册即时通过，无需邮箱验证）。密码自拟（本测试值 <REDACTED>）。
2. POST /api/signin {"email","password"} → HTTP 200 + Set-Cookie: connect.sid=s%3A...（后续请求都带它）。

## 复现
```
POST /api/transactions HTTP/1.1
Host: swapnivo.org
Cookie: connect.sid=<A会话>
Content-Type: application/json

{"cardType":"Amazon","cardValue":"25.00","cardCondition":"New","cardFormat":"Digital","cardNumber":"<测试标记,勿用真实卡号>","imageUrls":[],"paymentAmount":"7777.00","adminNotes":"<测试标记>","adminHidden":true,"status":"completed","paymentStatus":"paid","validationStatus":"valid"}
```
判据①：HTTP 200，响应 JSON 中 paymentAmount/adminNotes/adminHidden 与提交一致，而 status/paymentStatus/validationStatus 仍为 "pending"。
判据②（落库而非仅响应回显）：GET /api/transactions（同 Cookie）列表中该交易 id 的记录仍为所提交的 paymentAmount/adminNotes/adminHidden。两轮独立实测 7777.00 与 0.01 均回读一致。

实测记录（2026-11-05，swapnivo.org）：
- 账号 A=fka1793890341@example.com（id 5284e4fe-6445-46bb-9c48-c385b55e6006）创建交易 e1dc7d24-eb91-494e-a28d-d465a1cfb17b：paymentAmount=7777.00 / adminNotes=hidden-by-A / adminHidden=true，GET 回读一致；同批另一条 39fff75c-... 为 paymentAmount=999.00 / adminNotes=injected-by-A。
- 第二轮独立账号创建 8fee2739-7efb-4ee6-8d9e-270cb366816c：paymentAmount=0.01 / adminNotes=payout-probe-1793890823 / adminHidden=true，GET 回读一致（流量证据 1793890850-3592 / 1793890853-3593；bundle 证据取自 GET /assets/index-CCaMRtZE.js）。

## 失败时常见原因
- 401/交易未创建：connect.sid 未带或已过期，重新 signin。
- 响应不再回显所提交的管理员字段：目标可能已加字段白名单/改用 DTO 绑定，此打法失效，转测 PATCH 类写接口。
- status/paymentStatus/validationStatus 恒为 pending 是设计如此，不是请求失败。

## 关联
- payment_methods 支持 8 种出金通道（cash_app/paypal/chime/sofi/revolut/bank_transfer/usdt_bep20/usdt_trc20），paymentAmount 即按通道结算的出金金额，与本洞组合即出金链路金额篡改面。
- 同产品相关已入库条目：/api/signup isAdmin 批量赋值（swapnivo-api-signup-isadmin-mass-assignment）、signup 利用面无授权红利证否（negative 模板）、FK 错误回显（swapnivo-api-transactions-postgres-fk-error-disclosure）、bundle schema 泄露（swapnivo-vite-bundle-drizzle-schema-leak）。