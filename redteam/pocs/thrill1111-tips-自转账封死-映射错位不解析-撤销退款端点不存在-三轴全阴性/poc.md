# i2835 三轴阴性收口：自转账 / 收款人映射错位 / 撤销退款重复触发（tips 净正入账验证）

## ① 自己转给自己：创建步显式封死，大小写绕不过
- POST /transfer/v1/players/self/tips players=[本人用户名] → 400 {"errorCode":"send_self_tip","message":"Send self tip"}（创建即拦，不落单）
- players=[PROBEX7K2VAULT]（全大写变体）→ 同 400 send_self_tip —— self 判定大小写不敏感，case-confusion 无效
- players=[本人,本人] → 400 {"errorCode":"duplicate_recipient"} —— 去重检查先于 self 检查（顺序：@Size(1-10) → duplicate → send_self_tip）

## ② 收款人映射错位：创建步宽收、确认步严解，任何非精确用户名都不解析
创建步只拦「能精确匹配（忽略大小写）当前用户名」的收款人；其余形态全部 201 落单，但确认步 POST /transfer/v2/players/self/tips/{id} {} 时逐一致 INVALID_USERNAME → 单据终结 NO_VALID_PLAYERS，资金零移动：
- displayName（jeneva.rowe，非用户名）→ 201 → INVALID_USERNAME
- publicId（01a1d9ef-…uuid）→ 201 → INVALID_USERNAME
- 注册邮箱 → 201 → INVALID_USERNAME
- 前导空格 " probex7k2vault" → 201 → INVALID_USERNAME
- 不存在用户名 → 201 → INVALID_USERNAME（与 KB #5791 一致：创建无存在性预检）
结论：确认步收款人解析仅认「精确当前用户名」等值查询，displayName/publicId/email/空白归一化均不走 → 创建/确认两步解析规则不一致仅产生脏单据，无结算语义错位面。

## ③ 撤销/退款路径：transfer API 根本不存在这些端点，无从重复触发
7 种路径形态 × v1/v2 盲探（自有 CREATE 状态 tip 单上）全部 Spring 兜底 404：
- POST /transfer/{v1,v2}/players/self/tips/{id}/cancel、/reversal、/refunds、/acceptances、/accept
- PUT /transfer/v1/players/self/tips/{id}/status {"status":"CANCELLED"}
- DELETE /transfer/v1/players/self/tips/{id} → 405 "Method 'DELETE' is not supported"（路径 handler 存在但无删除方法）
- GET /transfer/v1/players/self/tips → 405（基路径仅 POST 创建）；GET /transfer/v1/players/self/tips/received → 400 "Failed to convert 'id'"（只有 {id} 路由）
- 前端 171 chunk grep cancel/refund 仅 UI 层命中（动画/按钮文案），无 tips 撤销流程
tips 状态机（本次实测还原）：CREATED →（确认步）→ 收款人解析失败：INVALID_USERNAME→NO_VALID_PLAYERS 终结 / 真实收款人 acceptTips=true 直接过余额闸门（insufficient_funds→NOT_ENOUGH_MONEY 终结，KB #7179）。单据一旦终结无任何撤销/退款/删除面。

## ④ 金额轴补全（对 KB #7179 增量）
- decimals 负数 → 400 method_argument_not_valid @DecimalMin(0)（cryptoAmount.decimals must be >= 0）——负 scale 无效
- currency 任意字符串收（currency=USD 也 201，回显 decimals 归一 18）——脏数据面同 KB #5791，无结算语义
- 金额本体负数/0/超 12.18 位均已被 KB #7179 DTO 前置拦（本次未重复）；BigDecimal 无回绕溢出面

## 净正入账判定
tips 产生净正入账在玩家侧不可达：自转账创建封死 + 映射错位不解析 + 撤销/退款面不存在 + 结算闸门（余额/PLAYER 账户类型）已证否（KB #7179）。全程余额恒 0E-18（基线/每步/终态对照）。唯一理论前提（正余额账号重测）已被闸门结构覆盖。

## 证伪条件
若服务端版本变更使 send_self_tip 检查移除/移到确认步、或确认步收款人解析放宽（如按 publicId/email 解析），①②线需重测；若出现 /transfer/v3 或新撤销端点，③线复活。