# 钱小乐贷款后端主机映射 + 鉴权头还原（i2329，2026-11-11）

## ① loan.shurongdai.cn 实为空壳前端（非贷款后端）
- 源站 103.41.0.227 直连 / → 200:350B 空 title 壳页，只加载 sc.shurongdai.cn/rongshuweb/src/p/index/5.4.0/index.ea71756777.js（342B 空导出 stub，update-time 2024-08-19，前端已下线）。
- /armani/、/v1/、/api/ 等全部 404→4208B「系统升级中」维护 SPA。无任何 API 面（印证 #2078）。

## ② 贷款域真实后端（h5Loan 3.3.0 bundle 还原，区别于旧 wallet 2.0.0 bundle 的 api.shurongdai.cn/armani/）
生产：
- **spore（登录）** = https://user.shurongdai.cn:8443/ → spore/userCenter/trySendMsg.do、captchaLogin.do
- **prada（贷款业务）** = https://prada.shurongdai.cn/prada/ → borrow/listBorrow.do(放款明细)、borrow/getBorrowDetail.do(借款详情)、my/getRefundBorrow.do、my/doRepay.do、borrow/repayCalc.do、borrow/agreement.do、armani/getLoanAgree.do、armani/getPageSeqInfo.do
- **moon（实名/OCR）** = https://moon.shurongdai.cn/moon/ → applyInfo/realName.do(实名)、applyInfo/getIdOcrInfo.do(身份证OCR)、wallet/info.do —— 独立主机 502 上游死；但经 api.shurongdai.cn/armani/moon-eps/moon/ 仍可达（10201）
- 旧别名：api.shurongdai.cn/armani/（=prada，55 个 .do 仍活）
测试环境：dymapi.shurongdai.cn(175.25.16.36)/prada/ 与 /moon/（404 未部署或白名单）；sandboxapi.shurongdai.cn/hermes/ 与 /armani/（wallet 2.0.0 bundle 里的 sandbox 主机）。

## ③ 鉴权机制（checkToken 会话过滤器，ryyqh5 侧）
- 请求头：`appId: 8`、`source: ryyqh5`、`uid: <登录返回>`、`accessToken: <localStorage ryyq_accessToken>`（axios defaults.common.headers，源码 `headers.common.appId="8";headers.common.source="ryyqh5"`）。
- 注意：**与 coocapi 不同**——coocapi 用 `Authorization: Bearer <token>`+`uid`（appId=12），ryyqh5 用 `accessToken` 明文头（appId=8）。打 checkToken 别用错头。
- 登录流：spore trySendMsg.do 先要过图片验证码（10508「需要图片验证码」）→ captchaLogin.do(POST appId=8/deviceId/unionId=手机号/captcha=短信码) → 返回 {accessToken, uid}。
- 假 accessToken/uid/缺头 一律 10201「登录状态异常」，无 fail-open；query/cookie 注入无效（印证 #2118）。

## ④ 结论（阴性收口）
实名(loadRealName/realName)、身份证OCR(getIdOcrInfo)、银行卡(bankcard/list)、放款明细(listBorrow/getBorrowDetail) 九字段接口全部 session 门控；4 个豁免接口(bankcard/list=10001 服务异常、getLoanAgree=10008、repayOpResult=code0 无数据、getSimpleProductInfo=10003 参数错误)无 IDOR 可乘；匿名数据读取面正式收口。取数唯一路径=合法 accessToken（spore captchaLogin，需图片验证码+短信码，属凭据强度验证红线之外），或 #2327 正在深挖的 checkToken 伪造线。