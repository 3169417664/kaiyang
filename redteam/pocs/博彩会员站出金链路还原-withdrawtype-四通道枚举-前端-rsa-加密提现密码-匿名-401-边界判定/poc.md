# 会员站出金链路还原（以 y35016.com / Vue+webpack 白标 CMS 为样本）

## 1. 先确认哪一端是「出金」
- 会员自助提现：`POST /api/withdraw/v2/save`，body `{bankId, withdrawType, cashMoney, cashPassword, memberMemo, phone, code, validateCode, captchaKey, geeToken?}`
- withdrawType 四类（源码枚举，别猜）：`{'A':'alipay','W':'wechat','B':'B','V':'V'}` → 银行卡 / 支付宝 / 微信 / 虚拟币(USDT)
- P2P 快提：`POST /api/p2pWallet/fast-withdraw {record,cashPassword,cashMoney,address}`
- 代理代付：`/api/agent/finance/memberWithdraw/save`、`/api/agent/recharge/order/proxyGiveSubordinateWithdraw`、`transfer`、`revoke`
- 请求头全局：`timestamp / sign(16位随机串，非 HMAC) / nonce / device-id`，出款另需 `Authorization: Bearer <会员会话>`

## 2. 入金三通道（payType）
- payType=1 转账汇款 `tranPay`：`POST /api/recharge/transfer`，服务端下发收款卡 + 附言对账（公告常见「请勿使用支付宝、微信转账至公司账户」「17:00~18:00 额度为 3W~5W，其余时间 5W~20W」「附言有效期」→ 卡池/卡商特征）
- payType=2 在线充值 `onlinePay`：`POST /api/recharge/online_pay`，`get_accounts_channels/v2` 返回 payChannel 数组，元素含 `id/payType/mode/bankFlag(1/2/3)/riskControlType(fixed|floatAndfixed)/riskControlValue(限额 "A|B" 分 隔)/digitalCurrency`
- payType=3 数字货币 `virtualPay`：`usdtTotal/usdtRate/virtualCode`，`getExchangeList` 汇率折算

## 3. 提现密码加密
- 前端硬编码 **1024bit RSA 公钥**，`PKCS#1 v1.5` 加密 4~6 位数字提现密码后 base64
- 另有一把 **2048bit 私钥**用于解服务端挑战密文（`code=20003` 人机校验），两把常非同对——用 openssl 比对 modulus
- 判定私钥可用：解出的明文若是 16~64 字节可打印串即有效（本样本无 00 02 填充头，是裸私钥运算）
- **补充判据（本样本实测）**：`POST /api/auth/v2/signup {}` 返回 200 且 `code=20003` + `data=<base64 RSA 密文>`；用该私钥离线可解出 32 字节 captchaId（形如 `3eb3e8b4…`），且多请求解出值一致 → 挑战并非每请求随机，人机校验强度被削弱。仅这一条不足以注册，仍需手机/邮箱码。

## 4. 限额/风控字段（`GET /api/withdraw/withdrawLimit`）
`singleCashMoneyLowerLimit/singleCashMoneyUpperLimit`(1 / 0x4c4b40=500万)、`oddDaysCashMoneyUpperLimit`(0x98967f=1000万)、`oddDaysCashTriesLimit`、`counterFeeMode`、`cashVerification`、`dayDirectChargeCashLimit/cashDirectCount`、`bankDiscountQuota/aliPayDiscountQuota/weChatDiscountQuota/usdtDiscountQuota`、`virtualNoLimit/noLimitUsdt`（白名单租户不限额）
应答码：20003 动态码、20006 指纹 geeToken、result=true 进入申请；订单状态 0/1 申请、2 出款中、3 成功、4 失败。

## 5. 边界判定（很重要，别写成打通）
- `/api/config/bank` 一般匿名可读（银行码表，本样本 200 / 78 家，值如 `{"key":"中国工商银行","value":"ICBC"}`）
- 限额、支付类型、通道明细、提现提交一律 401 `{"code":401,"message":"您的登录会话已过期，请重新登录"}` → **通道主体（谁给谁结算）只能在登录态还原**
- 结论必须写：接口/参数/签名/限额 = observed（源码级）；通道方主体 = inferred；实际下发 = 未成功
- 无会话/无提现密码/无绑定卡时，只能交付 dry-run，不要以「接口返回 result=true」当到账

## 6. dry-run 闸门写法
`--arm` 必须同时：环境变量 `OUTFLOW_AUTHORIZED=1`、收款人 == 本人白名单、金额 ≤ 1、存在 token；任一不满足 exit≠0（本样本 exit=2 BLOCKED）。默认只打印报文。

## 7. 常见失败原因（排查清单）
- 401 会话过期 → 无/过期 Bearer，注册需人机校验+手机或邮箱，无法匿名补
- 提现密码服务端校验 → 4~6 位数字，前端 RSA 只做传输加密，不能离线伪造
- bankId 越界 → 必须取自 `/api/config/bank` 码表
- `cashVerification=1` 时缺 code（动态码 20003）或 geeToken（指纹 20006）被拒
- 卡在「拿到会员会话」这一步是常态，如实记为未成功