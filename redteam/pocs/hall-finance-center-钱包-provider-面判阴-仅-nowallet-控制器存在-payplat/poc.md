## 结论
本租户（siteCode=30086）不存在第三方钱包 provider 商户，钱包 IDOR/绑定劫持轴无数据面。

## 证据矩阵
- POST /hall/api/finance/pay/NOPayList（guest，chipher）→ 200：count=3，30564 TRC20 / 30562 ERC20（merchAgentId=41329, merchCode=usdtnowalletpay）、60562 BTC（101329, btcnowalletpay），全部 walletType=noWallet，signKey=fc361cdb770aebc2126cc0dac989c896。
- POST /hall/api/finance/pay/payplatformlistV3（会员 token，明文）
  - {payplatformid:600188,payKind:100,...} → 41050「解析包异常」(键名错误)
  - {payTypeId:600188,payKind:300,...} → 41050「无法获取充值通道」
  - {payTypeId:720188,payKind:300,...} → 41050「无法获取充值通道」
- POST /hall/api/finance/pay/wallet/no/getUserInfo（会员 token，chipher）
  - merchantId=41329/101329（数字 agentId）→ 41050「Merchant code does not match this wallet controller」（本人/第二账号/随机 uid 全同）
  - merchantId=usdtnowalletpay/btcnowalletpay（merchCode）→ 41050「System error, please contact customer service」（全同，零字段回吐）
- POST /hall/api/finance/pay/wallet/{goubao,UPay,cbpay,bppay,...}/getUserInfo → 404 Not Found（仅实现 no 控制器）
- POST /hall/api/finance/pay/wallet/no/{bind,register,getMsgCode} → 404 Not Found（无写叶）

## 判据/注意
- merchantId 字段语义是 merchCode 字符串，不是 merchAgentId 数字。
- 41050 是 finance-center 通用业务门（offlineOrderV3/payBindCardV2/no/buy 同样 41050），不等于叶不存在。
- paycenter 侧 /pay/wallet/* 身份由会员 token 绑定（换 userId→311010），与 hall 侧同构无跨身份通道。