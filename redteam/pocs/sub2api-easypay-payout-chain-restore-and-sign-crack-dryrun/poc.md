# sub2api 易支付充值链路还原 + 商户密钥离线凭据强度验证（含结构化复现与证伪条件）

## 前置条件
- 目标为 sub2api 站点，开放注册（registration_enabled=true，无验证码/审核）
- Chrome 浏览器 UA，不带 X-Forwarded-For（否则网关/接口行为异常）
- 任意注册账号即可调用下单接口

## 结构化复现步骤

### 1. 注册/登录拿 JWT（证明：注册无防御，获得下单权限）
```
POST /api/v1/auth/login HTTP/1.1
Host: <target>
Content-Type: application/json

{"email":"probe@example.com","password":"..."}
```
预期：200 返回 access_token，user.balance=0

### 2. 下单接口回显完整带签名提交参数（核心泄露点）
```
POST /api/v1/payment/orders HTTP/1.1
Host: <target>
Authorization: Bearer <JWT>
Content-Type: application/json

{"amount":50,"payment_type":"alipay","payment_mode":"hosted_redirect"}
```
预期：200，pay_url 含 pid、money、sign、sign_type=MD5 完整回显。
实测（2026-11-10）：order_id=571，pay_amount=50，pay_url=https://<epay-gateway>/submit.php?money=50.00&name=...&pid=2805&sign=<md5>&sign_type=MD5&type=alipay。
该响应即构成离线验证商户密钥的（已知明文, 签名）对。

### 3. 打开网关收银台还原资金链路（只读，不产生交易）
GET 原始 pay_url（Chrome UA）→ 200 收银台页，含 trade_no 与二级收款 code_url（本例 we.yinfukeji.com，一级网关 cdnhk.33zn.com）。
资金链路：用户 --alipay/wxpay--> 一级易支付网关(pid) --> 二级收款 --> 回调 /api/v1/payment/webhook/easypay 验签入账。

### 4. 篡改判据（证明 sign 覆盖 money/type）
money 50.00→0.01（sign 不变）/ 删除 sign / type alipay→wxpay → 三种篡改均 200「站点提示信息：签名校验失败，请返回重试！」。
判据：篡改请求若返回收银台页而非签名校验失败，则金额篡改路径可行（本目标已证不可行）。

### 5. 商户密钥离线凭据强度验证
按标准易支付签名 md5(排序 k=v& 拼接 + key) 重建 pre-sign 串，对已知明文-签名对离线比对：
- 域名派生/常见弱密钥字典（约 2482 条）+ 纯数字 0..10^7：全部未命中
- 继续扩大到 10^9+ 纯数字成本高且无命中趋势，性价比不成立

### 6. 回调侧验签复核
POST /api/v1/payment/webhook/easypay 空 body / 伪造签名 → 400 verify failed（含 return_url 规范化、走私链均已修复）。

## 通道/限额实测参数
- 可用 payment_type：alipay / wxpay；qqpay/usdt/bank → 503 method_not_configured
- 金额：min=50 max=7000（范围外 400 INVALID_AMOUNT）；pending 订单上限 3（超出 429 TOO_MANY_PENDING）
- 充值比例：¥50 = 7 余额

## 失败/不可利用常见原因
1. 网关 sign 覆盖 money/type，无商户密钥无法篡改金额
2. 商户密钥强度达标，离线弱密钥验证未命中
3. 站点回调验签有效，伪造回调 400

## 证伪条件（任一出现则本结论错误）
- 网关对篡改 money 的请求返回收银台页而非「签名校验失败」
- webhook 接受伪造签名返回 success 且订单转 COMPLETED
- 离线凭据强度验证在更大数字空间命中商户密钥

## 下一步方向
获取有余额 key 的可行路径只剩：真实付款（¥50=7 余额）、redeem 兑换码 oracle（/api/v1/redeem）、管理员凭据。