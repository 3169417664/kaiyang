# sub2api v0.2.20 上游白盒基线（供 hema.beer fork 差分比对）

审计材料：/opt/artex/data/tasks/17/i1955/up0220/（Go 二进制 stripped 126MB + deploy 配置），自写 pclntab 解析器恢复 117040 个函数符号（funcmap.tsv），strings + objdump 定位关键实现；GitHub v0.2.20 树（4884 文件）已确认含 backend/internal/service、backend/cmd/jwtgen 等。

## ① 兑换码生成
- `internal/service.GenerateRedeemCode`（admin 批量为 GenerateRedeemCodes）存在；字符串含 `code_len`（长度可配）。
- 错误码族：REDEEM_CODE_NOT_FOUND / REDEEM_CODE_USED / REDEEM_CODE_LOCKED / REDEEM_CODE_EXPIRED / REDEEM_RATE_LIMITED（账号级限速，与 hema.beer 实测 404/限速 oracle 一致）。
- hema fork 兑换码格式 HEXA+12 位 hex（16^12 空间）与上游 code_len 可配机制不同 → HEXA 前缀是 fork 魔改痕迹，后续 worker 可把「兑换码格式/长度与前缀」作为 fork diff 判据；上游生成走 opaque token 随机生成器，未发现可预测计数器迹象（inferred，未完全反汇编还原）。

## ② JWT 密钥
- .env.example：`JWT_SECRET` 留空注释即“generated randomly at each startup”——上游默认行为是**每次启动随机生成，无硬编码弱默认**。
- 存在 `config.isWeakJWTSecret` / `config.generateJWTSecret` 校验与生成函数，且 ValidateConfig 会报 "jwt secret is required"（强制非空弱值拒绝）。
- 结论：上游基线无弱默认密钥可伪造；hema.beer JWT 伪造四件套已另行实测全阴（KB 负面情报）。fork 若魔改了 secret 处理，需另行取证——注意 `backend/cmd/jwtgen` 官方自带 jwt 生成工具，泄露的部署脚本/密钥文件是现实攻击面。

## ③ 渠道 key 存储加密（重点）
- `repository.NewAESEncryptor` + `payment.ProvideEncryptionKey`：敏感 key（渠道/account/payment 配置）在 DB 中 AES 加密，格式为 `secret_prefix + encrypted_len + decrypted_len` 的前缀密文（0x7a57750 附近字符串表实证）。
- 密钥来自 bootstrap：`ensureBootstrapSecrets` / `createSecuritySecretIfAbsent` / `generateHexSecret`，存于 `security_secrets` 表（migration 053_add_security_secrets.sql），校验“stored secret must be at least 32 bytes”。
- 含义：拿到 DB 只读=拿到密文**且**密钥（security_secrets 同库），AESEncryptor 可离线解密 → 对 fork 目标，读库路线（文件上传/RCE 后读 queryparametervalidationte 配置 + 拖 security_secrets + channels）依然直达上游明文 key，无需额外密钥服务器。
- API 输出侧有 `masked_key`（管理端回显脱敏，与 #1896 chunk 分析方向一致）。

## ④ payment 回调与订单状态机
- EasyPay：`easyPaySign` / `easyPayVerifySign`；字符串含 CanonicalizeReturnURL（剥用户 query）、sign 含 trade_status、alipay app_id mismatch 校验、query upstream returned invalid paid amount（金额一致性校验）、lookup order failed for out_trade_no。
- 状态机：PENDING/RECHARGE_RETRY/REFUND_PENDING/REFUND_SUCCESS，"order cannot be cancelled in current status"，expiry 对账任务 [PaymentOrderExpiry] reconciled paid orders。
- 结论：上游回调验签设计较严谨；hema.beer 三种伪造变体已实测 400 verify failed（finding#169 阴性一致）。剩余可疑点（fork 魔改面）：`payment.Decrypt` + admin_update_user_balance / admin 调账接口的访问控制——上游有这些函数，若 fork 未鉴权即成洞。

## ⑤ 余额扣减
- decimal(10,4) / (20,8) / (20,2) 金额精度；`BALANCE_NEGATIVE` 防负余额检查、no enough balance 中间件在转发前拦截（与 hema.beer 实测 INSUFFICIENT_BALANCE 403 一致）；存在 gateway_key_billing.go 计费路径。
- 未发现明显精度舍入洞（黑盒小额高频刷舍入差额路线 hint#1953 ④ 仍值得在 fork 上实测——上游用了足够精度）。

## fork diff 判据汇总（给后续 worker）
HEXA 兑换码前缀、registration_enabled/email_verify 行为、masked_key 是否保留、admin_update_user_balance 是否暴露给低权角色，是 fork 相对上游最可能的魔改点。源码级 diff 工作区：/opt/artex/data/tasks/17/i1955/i1986/（bin_strings.txt、funcmap.tsv、pcln.py、annot.py、src/tree.json）。
证伪条件：若 fork 修改了 AESEncryptor 密钥来源（如改为独立 KMS/环境变量），“读库即得明文 key”结论不成立。