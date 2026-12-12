# sub2api v0.2.20 官方源码四点定向白盒审计（i2008）

源码：/opt/artex/data/tasks/17/i1981/up/Wei-Shaw-sub2api-ec41309（v0.2.20 官方，hema fork 闭源）。
完整审计报告：/opt/artex/data/tasks/17/i2008/audit.md

## ① JWT 密钥：无弱默认（阴性）
config.go：jwt.secret 必须 ≥32 字节；缺失时 bootstrap 临时 "0"*32 后置空，真密钥由
repository/security_secret_bootstrap.go 用 crypto/rand 生成 64 hex，持久化在 DB 表
security_secrets(key='jwt_secret')。伪造 admin JWT 的现实路径 = 读 DB：
SELECT value FROM security_secrets WHERE key='jwt_secret' → 自签 HS256（claim 结构先解码
hema.beer 既有合法 JWT 确认）→ 打 GET /api/v1/admin/channels（goal 1897 联动）。

## ② 渠道 key 存储：主上游 key 明文（关键）
ent/schema/account.go credentials 为明文 JSONB（{"api_key":"sk-xxx"}），account_repo 读写
无 encryptor。AES-256-GCM(SecretEncryptor) 仅覆盖 channel_monitor 探测 key / TOTP / 插件
config；且其密钥 cfg.Totp.EncryptionKey env 缺失时每次启动随机生成不持久化。
payment 层 crypto.go 已 Deprecated："payment provider configs are now stored as plaintext
JSON"——易支付 pkey/pid 明文存库。
推论：任意 SQL 读 / dump / backup → 上游 key 与支付 pkey 全部明文可得。

## ③ 兑换码：上游强随机，hema 为魔改格式
上游 crypto/rand 16B → 32 hex，格式 XXXX-XXXX-XXXX-XXXX。hema 实测 HEXA+12hex 为 fork
魔改，安全性取决于未公开实现，黑盒不可进一步判定。

## ④ payment 回调：上游严谨，EXPIRED 入账为设计
easypay VerifyNotification：参数白名单+MD5 hmac.Equal 验签+pid 绑定；
confirmPayment 校验 provider key/metadata/金额容差。toPaid 允许 EXPIRED(5min 宽限,
paymentGraceMinutes=5)→PAID（"order recovered" 设计行为），hema 02:13 过期 02:14 入账
在宽限内。webhook 端点 GET/POST /api/v1/payment/webhook/easypay 无鉴权靠验签；未知
out_trade_no 返回 2xx（存在性弱 oracle）；验签失败统一 400 "verify failed"。
签名外无可篡改面；伪造回调仍需 pkey（明文存库，与②联动闭环）。