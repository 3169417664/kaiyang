# 判据（三轮实测，UTC 2026-11-13）
1. 正确签名 + 真实单号 → 200 / 2B "ok"
2. 正确签名 + 必不存在 orderid（ZZNOEXISTxxxx）→ 仍 200 / "ok"   ← ok 只是无条件 ack
3. 正确签名 + 必不存在 memberid=99999 → 200 / 0B（商户号必须在 Charges 商户表内才回 ok）
4. 字段名置换（out_trade_no/trade_no/sdorderid/orderno/orderId）、追加 trade_state/time_end、orderid[] 数组形态 → 全部 200 / 0B（ksort 固定字段集复算，多余字段即签名失效，无字段映射错误空间）
5. 终态核验：Pay_Trade_query trade_state=NOTPAY、agent_Order_show_oid_77 状态"未处理"、余额不变
结论：验签层通过≠置单；该接口回 ok 后订单层什么都不做。伪造回调置单此路不通，改走库改或 Charges 模块其它 action（return/callback 同名口）。