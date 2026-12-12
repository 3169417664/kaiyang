# 实测流程映射（自控账号、零余额）

## faBizType → 邮件/用途
| faBizType | msgType | 邮件标题 | 可用操作 |
|---|---|---|---|
| 101 | WALLET_2002 | Withdrawal Verification Code | POST /v1/spot/wallet/withdraw（提现） |
| 102 | WALLET_2001 | Add Withdrawal Address Verification Code | POST /v1/spot/wallet/withdraw/address（新增） |
| 104 | WALLET_2004 | Add Withdrawal Address Verification Code / 白名单 | PUT isWhiteList 分支（内部转账/白名单） |
| 105 | WALLET_105 | Withdrawal Address Deletion Verification Code | DELETE /v1/spot/wallet/withdraw/address/{id}?faResultId= |

铸造链：GET /v1/user/fa/getFaCheckItem?faBizType=N&amount=0&userName=&puzzleValidateString= → POST /v1/user/msg/doSendCode?codeType=<faItems[0].msgType> body{codeType,receiveAddress:<本人邮箱>,msgType:2,puzzleValidateString:"",regChannel:"ub"} → 读本人邮箱 6 位码 → GET /v1/user/fa/getFaResult?faBizType=N&faCheckId=..&emailCode=..

## 关键语义
1. 新增地址 POST /withdraw/address body={id:<币种-网络关联id，USDT/BSC=265>,address,name,memo,faResultId,isWhiteList:0}；id 不是 chainId(715)。
2. fa 单次消耗：成功或失败后立即重放同 fa → {"code":1,"msg":"当前操作已超时请重新开始您的流程"}。
3. 跨流程强绑定：102-fa 打 DELETE → "当前操作凭证无法操作当前流程"；DELETE 必须 105-fa。
4. PUT /withdraw/address/{id} 的 update DTO 只落 name（body 里 address 字段被忽略，链上地址不变）；仅改 name 免 2FA（KB624/finding#268），带 isWhiteList 变更才要 fa。
5. 提现 POST /v1/spot/wallet/withdraw 校验顺序实测：自有地址无 fa→WITHDRAW_026；不存在 addressId 无 fa→WITHDRAW_004；不存在 addressId + 合法 101-fa→仍 WITHDRAW_004（地址校验先于 fa）；自有地址+合法 101-fa→WITHDRAW_011（可用余额不足）。
6. 101-fa 以 amount=0 铸造后可被 amount=1 的提现请求接受；请求 body 的 address 换成与 addressId 存库地址不同的值仍到 WITHDRAW_011（一致性是否校验无法判定，余额检查先拦）。OTP 邮件正文只有 "Your email verification code for … is: NNNNNN"，不含金额/地址（2FA 未绑定交易参数的推断，未证实）。

## 注意
- 必须用移动端 UA（curl 默认 UA 会被边缘返回 HTTP 456 空体 "xxx"）；Authorization: Bearer + device: app + lang: en，禁带 user-id/account-id 头。
- 同一邮箱可能被并行任务共用：必须按邮件标题 + faCheckId 严格匹配取码，否则易拿错码（getFaResult 报 1307）。
- 零余额下最多到 WITHDRAW_011，无法验证 fa 与金额/地址的绑定与否；不要把它写成资金写入或 2FA 绕过。
