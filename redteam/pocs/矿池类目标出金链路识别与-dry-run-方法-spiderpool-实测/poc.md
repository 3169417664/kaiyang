# 矿池类目标出金链路识别（以 SpiderPool 实测为例）

## 判据：矿池 ≠ 支付网关
- 收款方式：矿工以 stratum+tcp 接入算力，矿池获得区块奖励；**没有充值页/收银台**。
- 结算方式：按 payMode（FPPS/PPS）+ fee + payLimit 日结到子账号余额，再每日自动链上付款到子账号绑定的 walletAddress。
- 出金终点 = 子账号 walletAddress；改地址通常需邮箱 Verification-Token + 2FA，且延迟一个付款周期。
- 所以“未鉴权读 walletAddress/hashrate”属于出金链路的**只读收款标识面**，不等于可执行出金。

## 取证顺序（只读）
1. `GET /v1/common/getCoinInfo`：拿 payMode/fee/payLimit/stratum 接入点（本目标未鉴权）。
2. `GET /v1/subaccount/getSubaccountInfoByCoin?subaccount=X&coin=btc`：拿 walletAddress 与多币种钱包字段。
3. `GET /v1/sp/subaccount/queryPaymentRecord` / `queryTransferToRecord`：拿 paymentDate/paymentAddress/paymentMoney/txId/paymentBizType/paymentStatus。
4. 官方文档（`/llms.txt`、`/llms-full.txt`、`miningpool-api.md`）与公告：拿结算周期、自动付款窗口、地址变更保护、提现门槛。
5. 前端 umi chunk：搜 `selfTransfer / modifyWalletAddress / getUserMinimumPayment / Verification-Token` 还原写链路与鉴权头。

## 通道表模板
| 通道 | 类型 | 收款方式 | 结算方式 | 接口 | 签名/凭据 | 账户标识 | 出金终点 | 证据 |

## 红线
- 只构造写请求不发送；`selfTransfer` 不提供完整参数（参数校验层回显即可证明存在）。
- 改钱包地址/划转/上链一律需明确授权 + 最小额度 + 回滚方案。
- dry-run 脚本本地生成临时 RSA 密钥自测 PKCS#1v1.5+MD5，不使用目标真实私钥。