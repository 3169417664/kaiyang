## 关键坑（本环境实测）
1) **charset 必须放 URL 查询串**：POST https://openapi.target86.example.com/gateway.do?charset=utf-8 ，body 里不要再依赖 charset。否则对部分 biz 参数会误报 `isv.invalid-signature`（假象，非真签名错）。
2) 证书模式签名：app_cert_sn=md5(issuerDN逆序逗号+serial)、alipay_root_cert_sn=根链各 RSA 证书 md5 用 `_` 拼接；sign=base64(RSA-SHA256(sorted k=v))。

## 判据
- alipay.trade.query 随机单号 → ACQ.TRADE_NOT_EXIST = 签名/身份有效
- alipay.fund.trans.common.query{product_code:TRANS_ACCOUNT_NO_PWD,biz_scene:DIRECT_TRANSFER} → ORDER_NOT_EXIST = 有转账权限

## uni.transfer 场景名进展（实测）
- transfer_scene_name=`佣金报酬` 是唯一合法值 → 越过场景名校验，返回 `TRANSFER_SCENE_REPORT_INFO_ILLEGAL`
- 其余（佣金/劳务报酬/服务费/退款/生活费/其他…）→ `TRANSFER_SCENE_NAME_ILLEGAL`
- report_infos 为空 [] → INVALID_PARAMETER 参数异常（进入深层校验）
- **未决**：transfer_scene_report_infos 的 info_type/info_content 合法枚举（中英文各试 ~30 个均 ILLEGAL）。下一步须查官方文档（opendocs.target126.example.com 为 SPA，需浏览器工具/无头渲染取正文）确认报备字段名。