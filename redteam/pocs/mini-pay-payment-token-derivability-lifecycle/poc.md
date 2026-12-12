# mini→pay payment-token 派生性与生命周期（阴性情报）

## 结论
- **不可派生**：同一订单两次铸 token 值不同（create-order vs create-payment；两次 create-payment 亦不同），token 不是订单属性（trade_id/order_id/outer-inner uuid/金额/店铺）的确定性函数。
- **派生公式 0 命中**：59 对真实 (trade_id, token) × ~100 公式（md5/sha1/sha256 的十进制 trade_id、sha256[:32]、十六进制 trade_id、outer/inner uuid 带/不带连字符、15 个常量盐前后拼接、trade_id+uuid）全部不匹配。
- **熵**：57 个 token 全为 32 位小写 hex，16 符号出现 101–137 次（期望 114），位置分布均匀，无内嵌 unix 时间戳，无重复 → 与 128bit CSPRNG 一致。
- **精确匹配**：大写、trunc16、trunc24、追加字符、单字符改动均返回 16312B 通用「already been expired」页（无 uuid/无 cookie）；不存在前缀/截断/大小写碰撞面。
- **不可跨单复用**：fresh token 追加其它单的 trade_id/order_id/mch_code → 仍 302 到本单 PSP，Set-Cookie seagm_store_id=本单 outer uuid，附加参数被忽略。
- **不绑 IP**：fresh token 换源 IPv6 出口仍成功 302。

## 生命周期
1. 首次打开：302 → PSP，`Set-Cookie: <token>=1; Max-Age=1800` + `seagm_store_id=<uuid>; domain=.seagm.com; HttpOnly`。
   - create-order 铸的 token 绑定 **inner** order_list uuid；
   - create-payment 铸的 token 绑定 **outer** trade uuid（= order-detail 的读取键）。
2. 二次访问（不带 cookie 也成立，服务端记录已读）：200/16340B「already been used」页，**仍回显 outer trade uuid 与 Go Back 订单链接**，但不再 302、不下发 cookie。
3. 超过订单有效期（created+14400s = 4h）：返回 200/16312B「payment link has already been expired」，**不回显 uuid**。故 uuid 泄漏窗口 = 订单有效期，与 30min cookie 无关。
4. 支付后是否失效：无法实测（需真实付款；自造单恒 pay_status=1 Pending Pay），属前置缺失。

## 对 order-detail 链的意义
- `/api/store/order-detail` 只需 outer trade uuid，匿名可读（同店他人/Guest/无 token 均可）。
- 已知 payment-token 的人可两步换出 outer uuid：先 302 一次，再访问同一 token 读「已用」页。
- 但 token 本身 128bit 随机且不可从 numeric trade_id 推出 → 「枚举整数单号→算 token→得 uuid」不成立，finding#189 维持 medium。
- 泄漏面：payment-token 一旦进 IM 预览/日志/Referer/截图，任何人在 4h 内可异地重放并换取订单详情（token 不绑 IP）。

## 复现要点
- mini 需 IPv6 直连：`curl -6 --interface 2a01:e5c0:f46e::<addr> --noproxy '*'`（IPv4 回 154B Service error）。
- 铸会话：公开 RSA 公钥 PKCS1v15 加密 `"ssoid|秒级ts"` → base64 → POST /api/store/current-user（M-Store: oppo-idr）。
- 建单：POST /api/store/create-order（type_id 3218=Steam Rp6,000，category_id 288，pay_method_id 1183）→ data.redirect 内含 payment-token。
- 铸新 token：POST /api/store/create-payment {"trade":"<outer uuid>"}（频率限制 400103 frequent operation 需间隔 ≥10s）。