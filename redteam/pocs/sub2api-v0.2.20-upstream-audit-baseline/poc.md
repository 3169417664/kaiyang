# Sub2API 官方 v0.2.20 白盒审计要点（适用于 hema.beer 等 fork）

源码基线：GitHub Wei-Shaw/sub2api tag v0.2.20；官方二进制 sub2api_0.2.20_linux_amd64.tar.gz 内嵌 180 个前端 assets（go:embed frontend/dist）。

1. **JWT**：cmd/server/main.go Version 可被 ldflags 注入（fork 版本串只是构建产物）；config.go JWT.Secret 未配时启动期 strings.Repeat("0",32) 占位、repository/security_secret_bootstrap.go 在 DB 初始化后 crypto/rand 生成 32 字节 hex 持久化 security_secrets 表，存量值 <32 字节直接报错 → 弱密钥面只存在于「运维显式配置弱值」场景。
2. **兑换码**：service/redeem_service.go GenerateRandomCode = crypto/rand 16B → hex 32 位大写 XXXX-XXXX-XXXX-XXXX；promo_service.go = 8B → 16 位大写 hex。均不可预测。
3. **key quota**：handler/api_key_handler.go CreateAPIKeyRequest.Quota *float64（USD 配额上限，0=无限）客户端可传属设计；消费扣账号 balance，key quota 只是上限（IsQuotaExhausted）。
4. **限速**：routes/auth.go register 5/min、login 20/min，Redis fail-close（故障时 429 不放行）；panel_rate_limit.go 对非公网 IP 跳过计数。
5. **易支付**：payment/provider/easypay.go ParseNotification：白名单参数采集 → easyPayVerifySign(MD5, pkey) → pid 与本实例绑定校验 → trade_status 映射成功/失败。回调伪造需 pkey 明文。
6. **out_trade_no**：service/payment_service.go orderIDPrefix "sub2_" + 日期 + 8 位随机。
7. **渠道 key**：api_key_encrypted 密文存储，SecretEncryptor 解密仅在转发瞬间。
8. **公开设置**：/api/v1/settings/public 回显 version 及大量功能开关（fork 指纹点）。