# 独角数卡 匿名下单链 + 收银台明文收款地址/金额 + 订单详情匿名读回

## 前置条件
- 网络可达目标站 443；无需任何账号/token/验证码。
- 目标为 dujiaoka 原版前台，支付通道含 epusdt（payway=23，USDT_TRcontrol channel0）。
- 只用自建测试邮箱/订单，不要动真实买家订单。

## 复现步骤（替换 TARGET 与 EMAIL）
1. 取表单 token 与通道：
   `curl -sk -c j.txt https://TARGET/buy/1`
   判据：200，含 `<input type="hidden" name="_token" value="...">` 与 `<input type="hidden" name="payway" value="23" ... data-name="USDT_TRcontrol channel0">`。
2. 匿名下单（自建测试单）：
   `curl -sk -b j.txt -X POST https://TARGET/create-order -d "_token=<TOKEN>&gid=1&email=qa_readtest_<EMAIL>&search_pwd=qa15041&by_amount=1&payway=23"`
   判据：302，`Location: /bill/<SN>`，如 /bill/CNQJ7WIUAJMK1E0R。
3. 追支付跳转：
   `curl -sk -b j.txt -L "https://TARGET/pay-gateway/pay%252Fepusdt/epusdt/<SN>"`
   判据：302 /pay/epusdt/epusdt/<SN> → 200 落地 `https://<收银台域>/pay/checkout-counter/<tid>`。
4. 收银台明文收款面：
   `curl -sk "https://<收银台域>/pay/checkout-counter/<tid>"`
   判据：200，含 `id="copy-token" data-clipboard-text="<TRON地址>"` 与 `id="copy-amount" data-clipboard-text="3.6"`。
   说明：收款为静态个人 TRON 地址（非代付出款网关），金额含区分订单的零头。
5. 订单详情匿名读回：
   `curl -sk -b j.txt https://TARGET/detail-order-sn/<SN>`
   判据：200，返回自建单全字段：订单号/邮箱/单价/数量/状态（待支付）。
6. 阴性基线（排除盲 200）：
   `curl -sk https://TARGET/bill/ZZZZZZZZZZZZZZZZ`
   `curl -sk -X POST https://TARGET/search-order-by-sn -d "order_sn=ZZZZZZZZZZZZZZZZ"`
   判据：200 错误页「出现错误了哟~ …不存在」，无订单字段。

## 失败常见原因
- pay-gateway 路径需双重 URL 编码（`pay%252Fepusdt`），漏编码会 404。
- /detail-order-sn 可能要求与下单同源 cookie（先 -c 再 -b）。
- epusdt/yipay 回调伪造（弱 key）在本目标不成立，回调面走强验签，别在这条线上耗时。

## 证据
kali-artex 本机 curl -sk 直连，2026-11-14；证据目录 /opt/artex/data/tasks/15/i15041/（buy1.html/bill.html/pay.html/co.out/os.html/sob.html/sobw.html/e1.html/e2.html）。