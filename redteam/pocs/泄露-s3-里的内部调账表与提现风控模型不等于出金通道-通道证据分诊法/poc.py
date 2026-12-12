判据与流程（实测版）：

1) 键名面：按前缀+扩展名分类。交易所公共桶常见前缀是 1/（币种图标+用户图）、<md5>/public（图片）、app/、flatflag/、pdf/、static/ —— 这些与通道无关。真正值得看的是 excel/、admin/、export/、config/、jar/。
2) 表格面：xlsx 用 zipfile 读 xl/sharedStrings.xml + sheet1.xml（无需 openpyxl）。表头若只有「用户ID|币种|数量|用户备注|后台备注」，就是后台批量调账导入单（加/减币、退款、划转模板），属于账本指令而非通道；通道表应出现收款账号/银行卡/钱包地址/商户号/费率/通道方等列。
3) 正文面：对全部 sharedStrings 与模型 strings 扫 0x 长地址、TRON(T...)、BTC(bc1/1/3)、邮箱、银行卡/开户行/IBAN/SWIFT/支付宝/微信支付/商户号/费率/通道。
4) 模型面：Java 序列化（magic ACED）先看类名。smile.classification.RandomForest / CART + 变量 approval_amount、approval_amountUsd、approval_currencyId、report_000000NN 是提现审批风控模型；不含 channel/merchant/address 即为风控层，不是出金通道。
5) 结论口径：只有同时具备「资金出口方式（银行/卡/链上/第三方代付）+ 通道凭据（商户号/API Key/私钥/签名算法）+ 回调或对账路径」才按出金链路推进；否则一句话定性为数据泄露，不虚构通道表。

实测样例（noahex-prod-public）：21,561 键、41 份 xlsx、719 份 WITHDRAW 模型，强通道词 0 命中、地址 0 命中 → NOT_A_CHANNEL。内部账本+风控模型的价值在于「谁被调账/提现审批特征」，不在于直接转账能力。
