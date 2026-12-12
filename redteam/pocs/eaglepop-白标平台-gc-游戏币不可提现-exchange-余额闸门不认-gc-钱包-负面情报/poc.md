## 已验证的请求/响应（eaglepop.us, 2026-11-11）
头：Tid:11, Channel:61002, Areacode:US, Language:en, token:<访客JWT>
1) GET /api/web/player/getWalletInfo → [{"currency":"SC","wallet":"0.00","freeWallet":"0.00"},{"currency":"GC","wallet":"12000","freeWallet":"0.00"}]
2) POST /api/web/pay/exchange {"currency":"GC","type":"CASH","payConfigId":60217,"withdrawAccount":"gc.test@example.com","withdrawName":"GCTest","method":"CASH","amount":50,"email":"...","phone":"...","historywithdrawalVerify":false}
   → {"code":10010105,"message":"10010105"}（余额不足；GC 12000 不被计入）
   amount=0.01/1/12000、currency=SC 对照、payConfigId=60218/60220/90216、body 加 walletType/currencyType="GC"/exchange:true 均为 10010105；GC 钱包与订单数不变。
3) POST /api/web/pay/checkExchange 同参 → {"code":10081045,"message":"Currency does not match the current recharge configuration"}
4) POST /api/web/cashConfig/GC/listNew {} → {"configCashList":[],"networksList":[],"remainBalance":"0.00"}
   POST /api/web/cashConfig/USD/listNew {} → configCashList 含 60217(CASH,min50,max10000,day100000) 等，currency=USD
   POST /api/web/cashConfig/fee {"currency":"GC"} → remainBalance "0.00"
5) POST /api/web/pay/listPlayerExchange {} → 仅 currency=USD（CASH/Paypal/DebitCard/Chime/BANK/Venmo）
   POST /api/web/pay/listExchangeBank {"currency":"GC"} → data:null；{"currency":"USD"} → 银行列表
6) type=virtual + network=TRC20/ERC20/BTC → 10081049 network does not match the configuration
7) APK libapp.strings 明文：GC ... cannot be withdrawn, sold, transferred, or redeemed for cash/merchandise/any other Prize；APK 无 GC→SC 兑换端点。

## 复用提示
- 同平台其他白标品牌：同样不要指望 GC 提现；关注 SC（现金）余额获取。
- exchange 余额校验先于币种校验，且无 OTP/流水/手续费；有 SC 余额即可 ≤5 笔/日、≤100000/日 测到人工提现前一步。
- 免费 SC 奖励（如 APP 下载 2.0 SC）被「完成任意充值」10160051 前置卡住。