## 1) Manager 单入口 RPC 口径
POST /<App>/Manager  body: {"para":{...},"beanName":"<Bean>","method":"<m>"}
- 必须带 `X-Requested-With: XMLHttpRequest`，否则一律 200/「参数异常」(约 12 字节)，很容易误判为接口不可用。
- 登录后会话 = JSESSIONID（+ 阿里云 SLB 的 SERVERID/SERVERCORSID 粘性 Cookie，需全部带上）；不带会话访问 *.jsp → 302 登录页。
- 同一 LB 的其它节点（如 :9200）可能完全是另一套应用，同一路径 404，不要用单端口结论外推。

## 2) 从 JS 提取全部 RPC：在每个 jsp 里 grep `Remoting\("(\w+)",\s*"(\w+)"`
菜单：MenuManager.getRoleSecurity → fcpath 给出全部功能页清单（资金相关页通常叫 bmb_cash/cash_apply/cash_record/account_shop/payset/payment）。

## 3) 出金接口识别（点单/收银 SaaS 典型）
- bmb_cash.jsp → CashManager.getShopAccount（店铺余额 remainder）、getRealDrawcash（可提金额）
- bmb_cash_apply.jsp → getCashAccount（绑定卡）、getSMSCode（短信）、**saveCashInfo（提现申请，出款写点）**
  saveCashInfo 字段：sid,sname,maid,bank(行号),bankname,cardno,elebankno,cardtype,cardbelong,issuebank,
  cardholder,drawcash,bankprovince,bankcity,smscode,operationid,tel,address
- bmb_cash_record.jsp → getMainRecord（提现流水，status 03=银行处理成功）——用它判断出款通道是否真实跑过
- bmb_account_shop.jsp → getAccountAlipay/Weixin、saveShopAccount/saveAlipayAccount/saveWeixinAccount（商户自有收单账户绑定）
- bmb_payment.jsp → PaymentManager.getPaymentList（「美团/大众」= 团购来源标签，**不是支付通道**，勿误报）

## 4) 是否“真实出金链路”的判据（实测口径）
① 有无第三方通道要素：mch_id/appkey/私钥/证书/notify 回调；② 余额规模：getShopAccount remainder 是否仅有 0.0~0.14；③ 提现流水：
getMainRecord 是否只有 2015-2017 年小额记录；④ 店铺名是否含“演示”。四者皆否 → 仅为业务功能，非可打资金链路，一句话收口。