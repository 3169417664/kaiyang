## 适用
拿到商户 alipay_app_id + 应用私钥 + 应用证书(alipay_app_cert) + 根证书(alipay_root_cert) 的泄露配置，需在线验证密钥是否可用 / 发起代付。

## 关键：签名串
- app_cert_sn = md5( issuerDN(逗号分隔, 逆序) + serialNumber十进制 )
- alipay_root_cert_sn = 对根证书链中每个 RSA 证书算 md5(issuerDN+serial)，用 "_" 连接（SM2/ECDSA 证书跳过）
- 公共参数 app_id/method/format=JSON/charset=utf-8/sign_type=RSA2/timestamp(北京时间)/version=1.0/app_cert_sn/alipay_root_cert_sn/biz_content；sign=base64(RSA-SHA256(sorted k=v 串))，POST 表单到 https://openapi.target86.example.com/gateway.do
- 坑1：issuer 拼接必须用逗号(,)不是 &，否则 isv.invalid-alipay-root-cert-sn
- 坑2：issuerDN 顺序为逆序 CN=...,OU=...,O=...,C=...

## 判据
- alipay.trade.query{out_trade_no:随机} 返回 ACQ.TRADE_NOT_EXIST = 签名有效、应用身份真实
- alipay.fund.trans.common.query{out_biz_no,product_code:TRANS_ACCOUNT_NO_PWD,biz_scene:DIRECT_TRANSFER} 返回 ORDER_NOT_EXIST = 有转账产品权限
- alipay.fund.trans.toaccount.transfer 已下线（OPENAPI_VERSION_TOO_OLD），必须用 uni.transfer

## 转账 biz_content
{"out_biz_no","trans_amount","product_code":"TRANS_ACCOUNT_NO_PWD","biz_scene":"DIRECT_TRANSFER","order_title","transfer_scene_name","transfer_scene_report_infos":[{"info_type","info_content"}],"payee_info":{"identity":"2088...","identity_type":"ALIPAY_USER_ID"}}

## transfer_scene_name 合法枚举（官方 SDK 4.40.1067 注释，8 个中文值）
现金营销、企业退款、佣金报酬、业务结算、二手回收、公益补助、行政补贴和退款、保险理赔
- 26年及以后新接入商户必须传该字段（本商户 app_id 2021006150614228 证书 2026 签发，属新商户）。

## info_type 配对规则（决定性）
info_type = transfer_scene_name + "说明"（例：场景「佣金报酬」→ info_type 必须为「佣金报酬说明」）。
info_type 不可重复填写。info_content 为自由业务描述（如「8月家政服务报酬」）。
→ 传 info_type=「佣金」或「佣金报酬」都不对，会被 INVALID_PARAMETER / TRANSFER_SCENE_NAME_ILLEGAL 拒。

## 金额约束
trans_amount：TRANS_ACCOUNT_NO_PWD 产品取值范围 [0.1, 100000000] 元 → 最小测试用 0.1，不能用 0.01。

## payee_info.identity_type 合法枚举
ALIPAY_USER_ID（会员ID）/ ALIPAY_LOGON_ID（登录号，此时 name 必填）/ ALIPAY_OPEN_ID / EXPRESS_DC_STFA（对公快捷卡）/ BANKCARD_ACCOUNT（银行卡号）。自转用商户自身 PID + ALIPAY_USER_ID。

## 更稳的解析接口
alipay.fund.trans.scene.query（biz_scene=DIRECT_TRANSFER, product_code=TRANS_ACCOUNT_NO_PWD）→ 查本商户实际已报备的转账场景，避免盲猜。

脚本样例见 /opt/artex；官方 SDK sources: https://repo1.target123.example.com/maven2/com/alipay/sdk/alipay-sdk-java/4.40.1067.ALL/alipay-sdk-java-4.40.1067.ALL-sources.jar