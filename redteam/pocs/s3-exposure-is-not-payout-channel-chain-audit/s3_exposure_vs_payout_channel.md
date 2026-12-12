# 判定：S3 桶暴露是否构成"资金下发链路/通道凭据链"

## 真通道必须能填满的 7 列
通道类型 / 收款方式→结算方式 / 域名+接口路径 / 参数与签名字段 / notify+return 回调 / 商户号+终端号 / 通道方主体线索（备案·证书·客服·公告）。

## 本次反面样本（bitradex 双生产桶，2026-11-09 只读实测）
- 键空间：1/user/pub 用户图 48,826；app/user/rpt 日志 zip 23,566；c4ca…/public/app 前端 8,711；admin/*.xlsx 分群名单；excel/{maker_userFund,spot_userFund,量化账户充值,节点退款,划转账户,报销,返佣,空投列表}；machine-learning-model/WITHDRAW/*.serializable 719；bonus/airdrop；pdf；flags。
- 无 channel/merchant/keys/config/wallet/settlement/secret 任一目录；关键词审计 56,787 唯一键名只命中 WITHDRAW 模型与 1 个图标。
- 日志包（2 zip / 5 log / 2,775 api 事件）：10 个 JWT 全 scope=auth|refresh、accountLevel=1、device=app，无 admin/merchant；无 withdraw 端点调用；只记响应体不记请求头/签名。
- 资金相邻端点全是 App 公开配置：/v1/otc/public/config、/v1/spot/wallet/third-deposit/support-coin、/v1/spot/account/visa/{cards,total/balances}、/v1/user/fa/getFaCheckItem（withdrawPrimaryAmount=2000/withdrawAdvancedAmount=10000）、/v1/spot/balance/public/currencies 的 withdrawStatus/ubcardEnabled。

## 判定口径
- 属 credential-exposure / 资金数据与风控模型泄露：JWT 可接管零售账户（KB#512 已实测 getGoogleSecret 明文 TOTP→提现 2FA 失效），台账/模型可离线画资金画像。
- 不属资金下发链路：没有通道方、没有结算接口、没有商户号/密钥/回调，无法做"收款方式→结算方式"表，也没有可 dry-run 的下发动作。
- 出金一步（链上 USDT 提现）需要真实有余额账户 + 明确授权，会造成真实资金移动 → 按红线只停在凭据/只读验证。