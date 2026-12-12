# Fiat 出款（Praxis Cashier）链路契约（2026-11-14 #2687 实测）

## 登录态
- POST /v1/auth/register {"email","password"} → 200（body 多一个字段会 403 WAF）
- POST /v2/auth/login → 200, Set-Cookie token=<Stytch RS256 JWT, 30天, role=PLAYER, publicId=玩家UUID>
- 前置：Session 需先 GET https://thrill1111.com/ 收 thrill-visitor-id（见 KB 5175）

## 出款两步
1. POST /fiat/v1/players/self/withdrawals {"amount":N,"currency":"USD|EUR"} → {id,url,authToken}（成功；url+authToken 为 Praxis Cashier SDK 重定向参数）
2. POST /fiat/v1/players/self/withdrawals/{id} {"otp":"<code>","uiTheme":"dark|light"} → {id,url,authToken}（确认步）

## 前置校验顺序（源码级回显，FiatWithdrawalController.initializePraxisCashierWithdrawal）
① fiat Wallet 必须存在（constraint_violation: "Wallet does not exist for <publicId> <CUR>"）
② KYC level 1（kyc_level_1_required）
③ 币种白名单（BRL → "Invalid fiat currency 'BRL'"）
④ amount/currency NotNull 逐字段回显
- GET 两个 self 接口 → 405（无历史查询）
- 存款镜像接口：POST /fiat/v1/players/self/deposits {"currency"} → 同前置校验

## 商户配置（前端 0.xubT2YKc.js 硬编码）
- SDK: https://cdn-gateway.securedepositform.com/sdk/js/praxis_cashier.v1_3.js
- 常量: 2527459332061274117 / 1456433 / 4d8wr6n7rwmy（疑似 merchant_id/凭据）
- Stytch project-live-e676a2a0-666c-45a2-9da8-70cb3e583af9
- faro: https://faro-collector-prod-eu-west-2.grafana.net/collect/3eadc8e07699ad12191b30f3bc003705

## 卡点
程序化注册账号无 KYC/fiat wallet，init 被 ②①拦下；KYC 走 Praxis 内联（国家+证件），未程序化打通 → 未见实际到账。