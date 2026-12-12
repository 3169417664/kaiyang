# gw.aolantu.cn（AA88）会员会话有效期实测与假阴性规避

## 现象（2026-11-11T07:29–07:33Z）
- 身份：i72352/token2.txt，payload `{"companyCode":"AAAA","currency":"CNY","merchantCode":"AA88","sysId":1,"userId":"2120332179897061377","username":"zzk88137"}`，`iat=1794361560`、`exp=1794620760`（未到期）。
- 请求：POST `/df-client/member/memberInfo`、`/df-client/balance/allBalance`、`/df-client/payment/getWithdrawInfo`，均 `{}`。
- 回显：三发全部 HTTP 200 / 108B，解密体逐字节同形：`{"body":null,"msg":"您的登录状态已失效","code":5004,"success":false}`。
- 对照：同一 token 在 2026-11-11T05:53Z（i77096）仍返回 200 业务数据（memberInfo/mobile、allBalance 0.0）⇒ 属服务端会话失效，不是令牌过期。

## 复用结论
1. df 线会员会话为**单活**：并发登录/重新注册会顶掉旧 session；JWT 的 exp 不能作为可用性判据。
2. 复测 `setPayPassword`、`addUsdt/addWallet`、`withdraw/order/create` 等资金链前，必须先重新注册或重新登录拿**新 token**；直接复用旧 token 得到的 5004「登录状态已失效」是**假阴性**，不得据此判接口不可用。
3. 注册链：`https://h5.e107.cc/#/login?loginType=register` → 易盾 jigsaw 可全自动通过 → `POST /df-client/member/usernameRegister` 响应内直接返回 HS512 会员 token（见 i72352/i73893，finding 486）。

## 本次已确认漏洞的可用性
`/df-client/balance/setPayPassword` 单字段自设支付密码的完整已验证 PoC 见知识库 `df-client-setpaypassword-single-field-selfset-aa88`（kb#27377，task#157 finding 记录，证据来自 2026-11-11T00:10–00:20Z，payPwd false→true 落库实证）；本次未新增复现，仅确认会话失效导致本轮无法续测。