# 博彩/支付白标站出金链路还原手法

## 适用判据
目标为博彩/充值/提现类前端（Next.js / React SPA），/api/<Controller>/<Method> 风格 JSON API，存在 window.__ENV 内联配置。

## 步骤
1. **抓 __ENV**：页面 HTML 与 `/_next/static/chunks/pages/_app-*.js` 中搜 `window.__ENV`，取 `PAYMENT_HOST`、`ENV_DB_HOST`、`SITE_ID`、`STATIC_HOST`、`MEMBER_HOST`。这是通道资源域与后端服务名的第一手来源。
2. **从 SPA 打包导端点全表**：`grep -oE '"[A-Za-z]+/[A-Za-z]+"' app.js | sort -u`。RTK Query 站点会把所有 endpoint 以字符串形式导出（如 `getDepositMethods:"Payment/GetDepositMethodsV2"`），比爬页面全得多。
3. **筛资金端点**：关键字 Payment/ Deposit/ Withdrawal/ Bank/ EWallet/ Crypto/ Transfer/ Redeem/ Balance/ Kyc。典型端点族：
   - 收款：`Payment/GetDepositMethodsV2`、`Payment/GetChannelBankInfos`、`Payment/GetDepositBankInfo`、`Payment/GetEWalletInfoSysList`、`Payment/GetSupportCryptoInfo`、`Payment/GetLineChannelForDpeosit`
   - 下单：`payment/CreateOnlineDeposit`、`payment/CreateLocalBankDeposit`
   - 出金：`Payment/WithdrawalReq|WithdrawalEWalletReq|WithdrawalCryptoReq`，前置 `GetWithdrawalLimit`、`KycCheck`、`GetWithdrawalBlockSetting`
   - 出金凭据落点：`AccountStrict/SetCustBankInfo|SetCustEWalletInfo|SetCustCryptoWallet`
4. **鉴权基线探测（只发空体 `{}` / GET）**：判 401 / 404 / 405 / 200。
   - 401 + `errorCode:114 "Challenge Default Error"` = 后端中间件统一拦截，需登录 JWT；不要浪费时间去爆破参数。
   - 404 = 该 build 未挂载该端点（前端代码旧于后端或反之）。
   - 一定放一个已知免鉴权 GET（如 `Config/GetSiteConfig`）做对照，排除代理/拦截器把全部请求打成 401 的假象。
5. **找签名实现**：正则扫打包 `createHmac|md5|signature|sign:|x-sign|apiKey`。命中第三方库（sha256 库模块、Datadog dd-api-key）要辨伪。若为 0 → 请求直接透传，鉴权 100% 靠 JWT Cookie，签名在服务端，前端无商户号/私钥可拿。
6. **通道枚举值**：打包里搜 `BankCard=1`/`EWallet=3`/`Crypto=4` 这类枚举，直接给出 paymentMethodType → 收款方式映射。
7. **通道域名归属**：`dig +short <pay_host> CNAME`，看是否与主站支付子域共用同一反代项目主机（如 `proj.<hash>.bplslb.com`）→ 证明同主体白标集群；对支付域试 `/`、`/pay`、`/notify`、`/callback`、`/api/*`，多数只回 `307 → http://localhost`（回源占位），说明该域只托管图标/二维码图片，没有可打的回调面。

## 阴性/卡点判据
- 资金端点全 401 且无前端签名 → 没有账号（授权）就走不下去；后续方向应是"账号取得"（注册链/OTP/会话），而不是继续在支付参数上打。
- 支付域 307→localhost → 无回调可伪造，停止该方向。

## 产物模板
payout_recon.py 双模式（baseline / dryrun）+ channel_table.csv；见 /opt/artex/data/sessions/conv-255/dryrun_out/。