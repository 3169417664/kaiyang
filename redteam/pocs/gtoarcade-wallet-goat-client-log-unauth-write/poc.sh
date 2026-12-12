# gtoarcade client-log 匿名写入面（含支付网关辅助接口通用探测法）

> 2026-11-11 合并更新：新增 mass assignment / 12KB / CRLF / 真实单 id 复现、读侧 401 变体、管理端 bundle 审计结论；
> 修正旧结论两处：①「≈5KB 连接重置为体大小防线」不再可靠（同目标 2026-11-11 12KB 直接 200）；
> ②「若员工后台渲染则存储型 XSS」经实测+代码审计证否，见同族 negative 条目。

## 一、目标特有证据（实测）

### 1) 零认证写入面
```
POST /api/v1/wallet/goat/public-process/client-log HTTP/1.1
Host: gtoarcade.com
Content-Type: application/json

{"orderId":"EXP-ORDER-1","amount":10,"errorMessage":"probe"}
```
响应：
```
HTTP/1.1 200
{"statusCode":200,"success":true,"data":{"logged":true},"message":"Event recorded"}
```
全流程无 Cookie、无 Authorization、无签名。

### 2) 校验链（错误消息即 schema 文档，逐环补参）
| body | 响应 |
|---|---|
| `{}` | 400 `orderId is required` |
| `{"orderId":"X"}` | 400 `Invalid amount` |
| `{"orderId":"X","amount":10}` | 400 `errorMessage is required` |
| `{"orderId":"X","amount":10,"errorMessage":"probe"}` | 200 `{"logged":true}` |

### 3) 输入无约束
- **无消毒**：`errorMessage="<script>alert(1)</script>"` / `<img src=x onerror=...>` → 200 原样入库；
- **无去重**：同 body 连发两次、同一真实提现单 id（24 位 hex）连发两次 → 均 200；
- **无长度硬限**：12KB `errorMessage` → 200；含 `\n`、`\r\n` 的伪造日志行 → 200
  （2026-11-04 曾观测 ≈5KB 时服务端重置连接 curl 000，2026-11-11 已不可复现，按"不稳定/可绕过"记）；
- **mass assignment**：追加 `playerMessage / responseText / category / reachedBank / status / userId` 等 11 个字段仍 200；
- **audit 污染**：`orderId` 可填真实提现单格式 `GTO-<ts>-<8hex>`（如 `GTO-1793825854752-deadbeef`）或真实 24 位 hex 单 id + 任意金额 → 对账/客服排障数据可被匿名混淆。

### 4) 类型混淆 oracle（仅泄实现，无写入副作用）
```
errorMessage: {"a":1} → 500 {"message":"body.errorMessage?.trim is not a function"}
orderId:      {"a":1} → 500 {"message":"body.orderId?.trim is not a function"}
```
无栈、无 SQL 报错 —— 说明是 Node/Express + 显式 `.trim()` 校验，不构成注入。

### 5) 性质判据：不调用支付网关
响应即时、无 REFID/网关返回码；与同族 `public-process`（真调网关、回显 approved/REFID）性质不同。
同族对照：`POST /wallet/goat/3ds-failure {}` → 401；`POST /spin-purchase/goat/process {}` → 401；
6 个猜测 public-* 路由全 404 Express "Cannot POST" → public 面仅 process + client-log 两个。

### 6) 读侧与 XSS 升级面（证否）
- `GET /api/v1/wallet/transactions/admin/payment-errors` → 401 `{"message":"Unauthorized request"}`；
  双斜杠 `/api/v1//wallet/...`、尾斜杠、`/.`、query 变体、经 staging 反代（与生产共用后端）均 401；
  `Authorization: Bearer null` → 401 `jwt malformed`；自签 HS256 → 401 `invalid signature`（真实验签，无中间件绕过）；
- `GET` client-log 本身 → 404 `Cannot GET`，无公开读侧；
- 管理端公开包 `https://admin.gtoarcade.com/assets/index-BmzHzP3o.js`（2,291,579 B）审计：
  payment-errors 页用 JSX children 文本插值 `{N.playerMessage}` / `{N.responseText}`（React 默认转义）；
  全 bundle `v-html` 计数 0；`dangerouslySetInnerHTML` 16 处全在邮件模板/邮件预览；
  `client-log|clientLog|client_log|errorLog|clientErrors` 命中 0 → 该数据在管理端无展示入口。
- **结论：存储型 XSS 链路不成立**，不能换 staff 会话、不能影响提现发起/下发；实际影响仅为匿名污染支付失败审计与对账轨迹。

## 二、影响定级
- 完整性：可批量伪造任意 orderId/金额/时间的"支付失败"记录，污染对账与客服判断（medium 上限，实操偏 low）；
- 可用性：无速率限制、无去重 → 存在日志/存储放大面；
- 机密性：无（无公开读侧）；
- 资金：无（不调网关、不改订单/钱包状态）。

## 三、修复建议
1. 端点加认证/签名（客户端会话 JWT 或与订单绑定的短期票据），并校验 `orderId` 归属当前用户；
2. `orderId / amount / errorMessage` 白名单 + 长度上限（≤1KB）+ 去控制字符（`\r\n`）；
3. 按 `(orderId, 客户端标识)` 去重并限流；
4. 结构化字段 + 参数化存储，禁止原样透传客户端文本；
5. 管理端对所有外部来源字段统一转义，并收紧 CSP（当前已含 `script-src 'self'`）。

## 四、通用打法：支付网关「只定义未调用」辅助接口探测法
1. 前端 bundle 里找「API 封装层定义了导出但全部 chunk 无调用点」的 `public-*` / `client-log` / `3ds-failure` 类端点——大概率是站外门户/App 调用或遗留面，鉴权常缺失；
2. `{}` 起步看首个校验错误 → 逐环补参数，错误消息就是 schema；
3. 每个已知字段做类型混淆（数组/对象），`?.trim is not a function` 类 500 既泄实现又可当参数处理 oracle；
4. 判性质：回显 REFID/网关响应码 = 真调支付网关（**红线：绝不枚举真实 paymentToken，命中即对真实持卡人真实扣款**）；即时 200 `{"logged":true}` = 纯日志面；
5. 日志面四连测：HTML/脚本入库、同内容重复、大 body（1KB vs 12KB）、真实订单格式 orderId 挂载；
6. **不要默认"日志注入 → 后台存储型 XSS"**：先验证读侧鉴权与前端渲染方式（v-html / dangerouslySetInnerHTML / JSX children + 是否存在展示页），三者任一不成立即不能升级，按审计污染定级。
