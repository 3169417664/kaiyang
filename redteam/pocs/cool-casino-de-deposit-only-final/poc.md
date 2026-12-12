## 结论
cool-casino.de（prod，136.243.127.207，Apache/PHP）为 **deposit-only** 站点，不存在现金/第三方货币出款面。任何“打到出款/提现到账”的尝试在该站不可达，除非另找管理后台或支付核心外部配置。

## 证据
1) `/account/aufladen/`（有效会话下抓取，278656B）38 个表单，全部：
   - `<input hidden purchase_kind=points>`
   - `offer_id` + `payment_method` + `payment_request_id(32hex)` + `checkout_quote(64hex)` + `val`
   - 每个表单明文：“You are purchasing virtual game points for use at Cool-Casino. Cash payouts or voluntary exchanges for money, Cuneros, Klammlose or Shimlys are not offered.”
2) offer→通道：1-8 PAYPAL/BANK_TRANSFER（2.99–199.99 €）；11-18 CUNEROS；19-24 KLAMMLOSE；25-32 SHIMLYS。
3) payment-core 迁移 SQL（test 副本 `/system/sql/migrations/2026-07-27_payment_core.sql`）：cc_payment_methods（supports_points/supports_premium/minimum_amount/requires_linked_account/requires_password）；cc_payment_orders（source_amount/source_currency→converted_points/fulfillment_points/purpose/offer_id/status）；**无 payout/auszahlung 表**。
4) 线上 `/register/` 页脚：“Cool Casino is for entertainment only. Real-money winnings and withdrawals are not available.”
5) 历史 `/account/payout/`（interface_name_payout/auszahlung_menge/interface_password）登录态 GET/POST 一律 302→`/account/`，匿名 200 登录页；已下线。

## 给后续 worker
- 不要再枚举 `/payment/` 的出款/退款/转账 action（已闭合为 start/withdraw/cancel/receipt，withdraw 是德式合同撤回声明）。
- 不要再试 `interface_name_payout`/`auszahlung_menge` 字段。
- 真正残余价值在 `../coolcasino-config/payment.php`（商户号/签名密钥，webroot 外）与 `/modern-admin/` 后台，而不是玩家端出款接口。
