前提：shanghu/123456 商户会话（PHPSESSID）。
1. GET /agent_Withdrawal_payment.html?num=1000 → 200，16 行提现单全字段（金额/手续费/到账/银行/支行/卡号|户名/省/市/提交+审核时间/状态）。
2. GET /User_Withdrawal_index.html?num=1000（跨模块同回显）；status=0/1/2/3 过滤可用（0未处理/1处理中/2已打款/3已驳回）。
3. 单条详情类 action（show/detail/info/oid 变体）不存在，列表即详情。
关键证据行：w_id=1 100000 元 已打款（2024-09-20 提交/2026-07-07 审核）；w_id=7 1000 元 刘凡/建行<REDACTED> 当日打款；8 笔驳回单（杨童/中行、大就、周杰伦/建行）。
伴生：agent_Order_show_oid_<id> IDOR 定界 1–77（>77 404），35 成功/40,734 元。