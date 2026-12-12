# 为什么这条值得沉淀

同一目标上，匿名态枚举供应商 webhook 得到的是全量 `401/174`（Bearer catch-all），**不携带任何存在性信息**——你会以为"测过了"。换到 key+JWT 双凭证态后才有 `404/165`（不存在）与 `405`（存在但方法错）的分叉。这是两次结论完全相反的成本差。

# 三段式判据（可直接套用）

```
段 1  基线采样：对一个必然不存在的深路径 GET+POST 各 1 发
      → 记录 (status, body_len, md5(body 去 timestamp))
段 2  阳性对照 A：对一个已知 GET/PUT-only 的真实路由打 POST → 期望 405
      阳性对照 B：对一个已知 POST-only 的真实路由打 GET  → 期望 405
      两条都 405 ⇒ 你的探针在该凭证态下有判别力；任一不 405 ⇒ 停止枚举，先修凭证/入口
段 3  正式枚举：全批结果的 (status, len, md5n) 与段 1 逐字节比对
      同构 = 不存在；405 = 存在；400/216「Invalid parameter type for: X」= 被路径变量吸收的假命中
      422 = 进了语义层（真实存在）；401/174 = 鉴权 catch-all（无判别力，结论作废）
```

# 两个易踩的坑

1. **路径变量吸收**：`/v1/<族>/{productId}` 这类路由会把任意后续路径段吃成 productId，返回 `400 Invalid parameter type for: X`。它长得像"端点存在"，实际是父路由在兜底。扫描前先把这类路由列成白名单排除。
2. **命名空间想当然**：猜 `/v1/<vendor>/webhook` 全 404 时，正确结论不是"webhook 不存在"，而是"位置猜错了"。做法是先找出**任一**已知存在的同类端点（本例 `POST /v1/payments/webhook/stripe`），以它的父路径为锚点做兄弟枚举（`/v1/payments/webhook/{provider}`），才得到真实答案。

# 本例结论（目标侧负面情报，勿重复）

`/v1/payments/webhook/{reloadly,airtime,voucher,esim,giftcards,gift-cards,flutterwave,mpesa,crypto,manual,internal,ops}` 12 个候选 provider 全 404 ⇒ 供应商侧回调**从未实现**（不是被 kill-switch 挂起）。配合该 handler 已被证为空实现（body 不消费、订单/支付/通知三面零增量），"伪造回调→置 PAID→取码"链两头封闭。

`/v1/{payments,orders,transactions}/{p2p,settle,settlement,reconcile,mark-paid,mark-as-paid,confirm-payment,capture,manual-confirm,issue,grant,credit,refund,cancel,reverse,deliver,activate,activation-code,redeem}` 全 404；`/v1/orders`、`/v1/admin`、`/v1/internal`、`/v1/backoffice` 命名空间根亦全 404。

# 成本

98 发枚举 + 3 发基线/对照，包间 0.55s，全程 <3 分钟。