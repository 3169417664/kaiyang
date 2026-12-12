# createUserTokenOrder 回显点的字段级校验（负面情报）

## 结论
- 回显机制真实：受理（success）分支把 POST 原文逐字节前置，响应 `Content-Type: text/html; charset=UTF-8`，无 CSP / X-Content-Type-Options / X-Frame-Options（实测 413B = 257B 请求体 + 156B JSON；历史 s1 442B = 286B + 156B）。
- 但 `channel` 字段值参与服务端校验：`channel=<img src=x onerror=window.__m2=1>` → 200 / 80B / `{"success":false,"data":{"errCode":9020},"message":"Fail to process the order."}`，请求体不回显（无 marker、也无 &lt;img 实体）。s1 与旧 cloud 源站该 80B 响应逐字节相同（sha256 d19725d0853aaf88…）。

## 单变量对照（cloud，A/637795 会话 + 一致 DEVICETOKEN，plain JSON，amount=5e18）
| channel | 状态 | 长度 | 结果 |
|---|---|---|---|
| `m_vpos` | 200 | 413B | 257B 请求体逐字节前置 + success，建单 907345 |
| `<img src=x onerror=window.__m2=1>` | 200 | 80B | errCode 9020，无回显 |

## 用法/判据
- 想在其它动作或其它字段上复用"原文前置回显"：必须先用合法渠道值跑通 success，确认回显成立；再把标记放进**另一个**能通过校验的既有字符串字段，逐字段单变量测试（改一个变量、间隔 ≥7s）。
- 若任一字段在 success+回显下携带未转义标记，再做 headless 浏览器执行验证（同源 JS 可写 `Domain=.mathwallet.org` 的 PHPSESSID，叠加既有会话固定链）。
- 不要因为看到 413B/442B 回显就直接报 XSS——先确认标记真能出现在回显前缀里。

## 注意
- 9020 是"Fail to process the order"业务失败态，不等于参数格式错误（那通常是 8001）。
- 本次对照请求会在自控账号上新建一张 pending 订单（907345，未 confirm、未动资金），后续 worker 复用 A 账号时注意已有未完成订单。