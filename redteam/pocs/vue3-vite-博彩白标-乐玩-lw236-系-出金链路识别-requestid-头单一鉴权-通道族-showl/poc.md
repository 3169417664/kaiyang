## 指纹
- 首页 index.html → /assets/index-<MM-DD-HH-MM>-<hash>.js（构建哈希随时间变化，旧路径会 404，必须重抓 index.html 取当前 chunk 名）。
- 请求层：axios 实例拦截器 `e.headers.requestId = r.token`（token 来自登录会话），另有 `lang` 头；全包无 Hmac/CryptoJS/md5/JSEncrypt/JWT 密钥 → 前端无商户号/私钥，签名在服务端。
- 登录态失效统一返回 `{"data":"","message":"请重新登录！！","code":"60000"}`；成功 `code:"10000"`。老接口变体 `{"code":"60000","data":{},"message":"未登录或登录已失效，请刷新页面重试"}`。
- 未挂载路由返回 Tomcat 404 HTML；GET 请求返回 405 → 该网关只收 POST。

## 通道族（从 chunk `quotaRechargeFlow-*.js` / `AgentQuotaRecharge-*.js` / `agent_deposit-*.js` 提取）
- 付款方式枚举：`/api/pay/showList`（body {verifyState:2}），返回 list[].name/typeMark/secondLevelList[].subType/paySpecialConfigResDTO/flag(Y 可用)。
  分类判据：`/usdt|ubit/i` 或 typeMark=="szqb" → crypto（USDT支付）；`/代币|数字货币|ebpay|okpay|topay|kdpay/i` 或 typeMark=="ebpay" → token（代币支付）。
- 通道详情：`/api/pay/getChannel`、`/api/pay/switchChannel`、`/api/pay/getBankCode`、`/api/pay/bankList`、`/api/pay/getDepositBankInfo`、`/api/pay/getPayWayStatus`；通道返回 payCenterUrl、id、minPay/maxPay、trcFlag/ercFlag。
- 下单：虚拟币 `/api/pay/getCurrencyPayUrl{loginName,currencyType:"USDT",protocol:"TRC20|ERC20",payWay:<subType>,amount,device,returnType:"json"}`；代币/第四方 `/api/pay/submitThird{loginName,platformId:<channel.id>,payUrl:<payCenterUrl>,orderAmount,payWay:<subType>,useType,bankCard:"",bankCode:"",openId:1}`。
- 提现：`/api/withdrawal/withdrawal`(银行卡)、`/api/withdrawal/c2cwithdrawal`(C2C代付)、`/api/withdrawal/ebPayWithdraw`、`/api/pay/usdtWithdrawalSupport2`(USDT)；前置 getWithdrawConfig/withdrawfee/withdrawalSerialNumber/getLastWithdrawalInfo/getWithdSmsCodeFlag/getAlipayWithdrawalAmount。
- 资金凭据落点：`/api/bankInfo/bindAccount|agentUnBindAccount|getBindBankCard|queryPayPwd`、`/api/numberPay/bindUserBank|bindIdNum|bindUserPayPassword|generateSecretKey|bindUserSecretKey|getQRBarcodeURL|checkWithdrawalPw`。
- 代理结算：`/api/agent/getRechargeAgentInfo`(额度 rechargeAccount + agentDepositFlag 代存权限)、`getRechargeAgentRecord`、`getReplaceDepositAgentRecord`、`getAgentCreditlogs`；流水 `/api/agent/queryAgentWithdrawalInfo`、`queryAgentWithdrawReccords`。

## 鉴权基线探测（只发空 {} / GET，全只读）
1. 先打对照：已知匿名接口（如 /api/accountManage/getWinningInfo）应 10000；再打资金端点。
2. 判据：全 60000 → 服务端 requestId 校验有效，别再在参数上花时间，转向账号取得（注册/OTP/会话）或匿名信息面。
3. 405/404 → 路由未挂载或方法不对（本族只收 POST）。
4. 官方帮助中心（/api 匿名站点帮助接口返回的 site-help.json）可白拿结算规则：提款银行清单、虚拟币最低 200 元/1U 手续费、人工审核等，用于通道表「结算方式」列。

## 产物
只读探测脚本 dropin：循环 POST 空 {} 打印 code/message + 匿名证据接口采集 JSON 原文；dry-run 见 /opt/artex/data/sessions/conv-490/dryrun/。