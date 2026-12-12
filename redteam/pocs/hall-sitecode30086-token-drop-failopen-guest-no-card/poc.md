## 结论
30086 租户 fail-open 成立但无数据：任何**不带 token 头**的 /hall/api/finance/* 请求会被网关当成 guest/试玩身份送进 finance-center（响应带 x-env-go-biz-finance-center: 0），而该身份在该租户没有银行卡、提现账户、余额。

## 关键观测（A=staticToken / B=token 头整删 / C=随机 GUID）
- getUserBankCardList：A/B 200/88B {"code":1,"data":[]}；C 410099
- finance/certify/withdrawAccountInfo：A/B 200/95B 41050「您的账号无权限」
- finance/claim/withdrawAccount：A/B 200/108B {"code":1,"data":{"accounts":null}}
- finance/certify/checkAddWithdrawAccountStatus：A/B 200/98B 41050「试玩账号无权限」
- finance/certify/userWalletInfo：B 200/300B bind:0/rmbBalance:""（guest 模板）
- finance/certify/cashV3：B 200/98B 41050「试玩账号无权限」
- 阴性基线：random action → 404/9B Not Found
- staticToken/k1 与 1233/1382 完全一致（b2e3d672-… / 46233ef7d5e864a0）

## 复用提示
同族原语可零成本横向移植，但「有没有卡」取决于各租户是否配置了真实默认会员；30086 判阴。若要继续找银行卡 PII，应换租户（1233/1382 已证有卡）而不是重打 30086。