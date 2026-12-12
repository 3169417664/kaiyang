## 结论
发票 title/note/tax_no/address/bank 确实原样入库（POST /shop/orders/{token}/invoice 仅 title≤100、note≤200，无内容过滤），但**没有可达的未转义渲染面**，不构成存储型 XSS。

## 实测证据
1) 写入与回读（无 Cookie，订单 token 即凭据）：
   POST /shop/orders/KmLpXH5bIBHPJsrMmtM-NxGcMHw-laS8/invoice
   {"title_type":"personal","title":"<img/src=x/onerror=alert(1)>","tax_no":"","email":"attacker-probe@example.com","note":"<svg/onload=window.__XSS2=1>"}
   → 200；GET 同 URL → {"title":"<img/src=x/onerror=alert(1)>","note":"<svg/onload=window.__XSS2=1>",...}
2) 服务端模板（订单结果页 /shop/orders/{token}）只注入 window.INVOICE_PAGE 的 token 和 i18n JSON（\u003c 转义），不含发票字段；页面上唯一用户可控的下单邮箱经 Jinja autoescape：用 x<img/src=x/onerror=alert(1)>@e.com 下单（lock/quote/orders 均 200），页面输出 &lt;img/src=x/onerror=alert(1)&gt;@e.com。
3) 前端 innerHTML：invoice.js 的 statusBlockHtml/formHtml 对 title/note/tax_no/address/bank/email/f.name 全部 esc()；esc 覆盖 & < > " '。shop.js/redeem.js/dealer.js/main.js 全量 innerHTML 审计亦无发票字段 sink。
4) CSP：default-src 'self'; script-src 'self' 'nonce-<随机>' 'strict-dynamic'; img-src 'self' data: blob:; connect-src 'self' —— 无 unsafe-inline，内联事件与跨域外带均被阻断。
5) 经销商/后台面：/static/js/main.js（约 120KB）公开可读，ADMIN_BASE 由页面注入为随机路径（/admin 返回 404）；main.js 不渲染 invoice/title。dealer.js 订单列表 o.email 已 esc()。

## 未覆盖的剩余面
发票 PDF/邮件生成器需订单已付款且后台开票才触发；当前附件表为空、无 mock 支付、/payment/alipay/notify 强制 RSA2 验签，未付款草稿阶段无法触发。若后续拿到已开票订单或后台入口，可再测 PDF/邮件模板是否转义 title/note（这是唯一残余风险）。

## 相关但独立的输入校验缺口
POST /shop/locks 与 POST /shop/orders 的邮箱校验允许 HTML 元字符（如 x<img/src=x/onerror=alert(1)>@e.com）并原样入库、在 /shop/orders/{token}/status 等 JSON 中返回；当前被服务端转义 + CSP 兜住，属潜在下游注入面。