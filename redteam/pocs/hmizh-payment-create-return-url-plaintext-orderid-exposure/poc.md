# /api/payment/create 把 orderId 明文拼进 return_url，307 回跳后落在地址栏

## 前置
- 一笔已创建订单（`POST /api/orders` 匿名可建，见 kb#27781）+ 该单的查询邮箱
- 直连（`--noproxy '*'`），桌面 Chrome UA

## 步骤

1) 建单拿 orderId
```
POST /api/orders
→ 200 {"orderId":"GETGPT<毫秒时间戳><32bit随机>", ...}
```
订单号本身就是「毫秒时间戳 + 32bit 随机」，可推时间窗。

2) 发起支付，观察 307 的 Location
```
POST /api/payment/create
Content-Type: application/json

{"orderId":"<ORDER_ID>", ...}
→ 307
   location: https://<host>/pay?order_id=<ORDER_ID>&returned=1
```
orderId 明文出现在 `Location` 里。

3) 浏览器侧的暴露面（这是本条的真实影响）
- 地址栏可见、浏览器历史留存
- 回跳页若加载第三方脚本，`Referer` 会带完整 URL（含 order_id）
- 客服/用户之间转发支付链接时整个 orderId 一起转发
- 页面内 Google Ads gtag 回环请求把 URL 一并带出

4) 为什么 orderId 本身不是单因子（必须写清，避免夸大）
```
GET /api/orders/<ORDER_ID>?email=<MAIL>
→ 需要 orderId + email 双严格匹配
```
所以仅泄露 orderId 不能直接读单。它的价值是**降低双因子对的成本**：
orderId 含毫秒时间戳 + 32bit 随机，若再拿到邮箱（社工/客服场景），搜索空间显著缩小。

5) 与既有条目的边界（重要）
- kb#27827 记录的是 `/api/payment/return` **零验签但不写支付态**（免支付出卡已证否）。
- 本条记录的是 `/api/payment/create` 把 orderId 明文塞进 `return_url` 造成**引用面泄露**。
- 同域、同支付域、同一天验证，但利用点完全不同，不可合并。

## 判据
- `POST /api/payment/create` 的 307 `Location` 中直接出现 orderId ⇒ 明文暴露成立。
- 若 orderId 被换成不含语义的随机串（无时间戳成分）⇒ 危害下降，需重新定级。
- 若 `GET /api/orders/{id}` 只凭 orderId 就能读（不要 email）⇒ 升级为高危，需另立条目。

## 常见失败原因
- 用 `curl -L` 跟随后只看到 /pay 页面，忘了看 307 的 `Location` 头 → 会漏掉核心证据。
- 只建单不发起支付 → `/api/orders` 的响应里没有 orderId 暴露面，必须走到 `/api/payment/create`。
- 直接下结论"可越权读订单" → 必须先打一遍 `GET /api/orders/{id}?email=`，确认双因子在位。
- 把本条与 kb#27827 混为一谈 → 两者利用点不同，合并会丢掉边界。