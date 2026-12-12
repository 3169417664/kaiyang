2026-11-11 实测（task#17 exploit 会话，本机 python3 requests 直连 https://hema.beer）：
前置：注册 user JWT → POST /api/v1/payment/orders {"amount":50,"payment_type":"alipay","order_type":"balance","return_url":"https://hema.beer/payment/result?trade_status=TRADE_SUCCESS"} → 200（order 655/657，payment_mode=popup，pay_url 回显 submit.php 完整参数含 sign）。
关键观察：回显的 return_url 已被服务端规范化重写为 https://hema.beer/payment/result?order_id=X&out_trade_no=...&resume_token=<JWT>&status=success——用户注入的 trade_status 被剥（CanonicalizeReturnURL 修复），KB#241 的注入原语不成立。
仍测了三种伪造回调变体（POST /api/v1/payment/webhook/easypay，Content-Type: application/x-www-form-urlencoded）：
A) pay_url 原样参数 + 顶层 trade_status=TRADE_SUCCESS（未签名参数）→ 400 "verify failed"
B) return_url 截断到 ?order_id=X，其余段（out_trade_no/resume_token/status）走私为顶层参数 + trade_status → 400 "verify failed"
C) return_url 完整值整体 %26 内嵌编码 + trade_status → 400 "verify failed"
结论：验签串包含 trade_status（或全参数集），三变体全死。判据：任何非 400 "verify failed" 即需进一步分析；全 400 即该站回调伪造收口。