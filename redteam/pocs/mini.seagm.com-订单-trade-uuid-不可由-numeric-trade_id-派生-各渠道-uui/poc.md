## 结论（negative）
numeric trade_id（如 95538770）→ trade uuid（如 b45a9d2e-cff6-4861-8420-0efe6bd25790）的单向派生在 mini/pay 全部可测渠道均不成立。
唯一同时渲染 numeric 与 trade uuid 的是「payment-token 页面」与「owner 的 order-list / order-detail」，分别需要 token 与 uuid 本身。
→ /api/store/order-detail 的零归属校验（finding#189）维持 medium，不构成可规模化枚举的读取面。

## 关键实测（自造 oppo-idr 单 X: uuid b45a9d2e-…/trade_id 95538770/order_id 107531284；Y: uuid 884e8487-…/trade_id 95539199）
1. GET https://pay.seagm.com/mini/redirect?payment-token=<有效 token>
   → 302 Location: https://app.midtrans.com/... ；同时
     set-cookie: seagm_store_id=b45a9d2e-cff6-4861-8420-0efe6bd25790; path=/; domain=.seagm.com; HttpOnly
     set-cookie: <token>=1; Max-Age=1800
   同 token 再访问（已用过）→ 200「This payment link has already been used…」，正文仍含 https://mini.seagm.com/oppo-idr/orders/<uuid>（长期泄漏）
   /mini/redirect?trade_id=<numeric>（无 token）→ 500「Page is temporarily unavailable」+ 随机 seagm_store_id（非 uuid）
2. GET /select?trade_id=95538770&mch_code=seagm 持另一单(Y)会话 → 200/163827B：
   trade_id=95538770、tradePayAmount=6500、payUrl=/create?...trade_id=95538770；X uuid 出现 0 次；origin_sess_id=会话自身 uuid
   无 cookie / 随机 uuid / numeric / 他店 uuid cookie → 200/17642B「No authorization to access this trade.」
3. GET /seagm/process?mch_code=seagm&trade_id=95538770&pay_method_id=1183 持 Y 会话 → 200/37986B；唯一 uuid 是 My Orders 链接里的会话自身 uuid
4. POST /api/store/create-payment {"trade":95538770|"95538770"|107531284|invoiceId only} → "no trade order"；{"trade":"<uuid>"} → redirect(payment-token)+trade_id+order_id+amount，无 uuid
   归属缺失：Guest token(uid 10000) 也能为他人 uuid 铸 token
5. POST /api/store/order-detail：仅 trade uuid 有效（随机/数字/inner uuid/invoiceId+数字 → 68B fail），有效 → 923B 全字段（匿名可读）
6. order-list 严格 token；Guest/真实商户(7073918/7056558) 空；notifications/get-receipts 空
7. member /trade/view?id=、/ucp/order* 、www /ucp/support-help?trade_id= → SSO 302 / 404
8. EDM /trace/unsubscribe 只回显订阅邮箱；livechat preUrl= numeric order id（openChat({order_id: trade.id})）
9. 第三方泄漏面：mini 加载 GTM-PGKTSJW（GA4 G-D8Q0ZKK5GL / G-50SDM0DWBT，page_location）→ 订单页 URL(含 uuid)进 GA；订单页图标走 seagm-media OSS，Referer 含 uuid

## 复现注意
- mini.seagm.com 在 IPv4/记录代理下回 154B「Service error」，须 IPv6 源直连：curl -6 --interface 2a01:e5c0:f46e::<addr> --noproxy '*'（b00b 等地址可用，某地址失败后会整段被打成 154B，需换址）
- 只用自造单，未付款；串行 ≥3s
- 相关线索：pay /mini/redirect 把 trade uuid 写入 Domain=.seagm.com 的会员会话 cookie seagm_store_id（会被第三方托管 *.seagm.com 收到，fact#7962；member 采信客户端自选 id，finding#7681）→ 潜在会话固定/覆盖链，值得另测登录后是否迁移。