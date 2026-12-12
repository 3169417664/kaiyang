# Pay_Charges_notify 回调验签口受控利用（验签层通过，置单层未生效）

## 原理
- 目标为 ThinkPHP 3.2 四方支付聚合站。收款=收银台 Pay_Index.html（通道层全断连）；回调收单口 = /Pay_Charges_notify.html（与订单自身 notify 路径同名的收单口）。
- 商户查找层（Pay_Trade_notify.html / index.php?m=Pay&c=Trade&a=notify / Pay_Index_notify.html）将通道与验签隔离：同参数恒回 {"status":"error","msg":"不存在的商户编号!","data":[]}（62B）。
- 验签算法：ksort 参数拼串 + `key=<商户MD5KEY>` 后取大写 MD5。amount 由回调方自报且自签。
- 验签层认伪造签名（回显 "ok"），但置单/入账层未执行——回调闭环停在验签层。

## 前置条件
1. 商户号（如 10001）对应的 MD5KEY：可用 agent_Channel_Apikey.html 以商户支付密码提取（见 kb: binlizf-merchant-login-weak-password-123456-apikey-md5key-le）。
2. 商户面板登录会话（jar.txt，用于订单面板核对）。
3. 网络经 127.0.0.1:7890 代理。

## 复现步骤

### 1) 三态验签判定
同一订单/时间戳/字段集，仅签名三态差异：
- correct-sign → HTTP 200，body "ok"（2字节）
- wrong-sign（32×0）→ HTTP 200，body 空（0字节）
- no-sign → HTTP 200，body 空

请求体（urlencode）：
```
memberid=10001&orderid=control channel0241116163212462324&amount=100.0000&datetime=2026-11-13 22:22:49&transaction_id=TX20261113222249&returncode=00&sign=<ksort拼串+key=<KEY>的大写MD5>
```
判据：ok vs 0字节即签名正确性的可复现判据。

### 2) 查单确认置单未生效
POST /Pay_Trade_query.html
```
pay_memberid=10001&pay_orderid=<orderid>&pay_md5sign=<真实key大写MD5>
```
预期回显 trade_state=NOTPAY、time_end=1970-01-01 08:00:00 → 签名验过后置单/入账层未执行。

### 3) 面板核对（无资金影响）
GET /agent_Order_show_oid_<id>.html（带商户 Cookie）→ 状态"未处理"、成功时间 1970-01-01、余额不变。

## 通道表
- 收款：Pay_Index.html（通道层全断连）
- 回调收单：Pay_Charges_notify.html（验签可用，置单不生效）
- 资金下发链路验证：提现单（历史单 100000元→已打款，北京银行）

## 失败/卡点与下一步
- 卡点在「Charges 侧商户/订单归属层」：需要 G2 数据库通道或 Charges 模块参数（前缀字段/通道号）才能推进入账。
- 别再打 Pay_Trade_notify / Pay_Index_notify：恒回"不存在的商户编号"，已证否。
- dry-run + 受控单次在线验证完成、零资金影响。

## 脚本
notify_dryrun.py / charges_verify.py / tradeq.py / check77.py（产物落盘任务工作目录 i14340/）