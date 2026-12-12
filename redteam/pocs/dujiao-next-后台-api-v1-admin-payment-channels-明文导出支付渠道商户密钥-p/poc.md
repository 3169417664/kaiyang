# Dujiao-Next 支付渠道明文商户密钥/网关地址泄露（资金链路上游身份暴露）

## 前置
- 已有后台超管会话（本例 admin/admin666 弱凭据登录 admin.<target>/api/v1/admin/login，拿 24h JWT，见 kb 条目 2057）
- 导出端点：GET /api/v1/admin/payment-channels，头 Authorization: Bearer <JWT>
- 判据：HTTP 200，data 数组含全部渠道配置，商户密钥/网关地址/费率明文可读

## 导出内容（本实例）
- 渠道 1（epay）：merchant_id=1000，gateway=http://<上游IP>:9999/...，merchant_key 当前为占位值 "x"（2026-10-10 被改写），但 pid 与真实上游网关地址暴露
- 渠道 2（epusdt）：pid=1001，secret_key=<64hex>（已导出，此处脱敏），gateway=https://pay.<target>/...，2026-10-10 起停用

## 签名结构（源码 internal/payment/epay/epay.go buildSignContent/signMD5 核准）
- epay：md5(参数按 key 排序拼接 + MerchantKey)，VerifyCallback 同算法
- epusdt（assimon/epusdt）：同为 md5(sorted params + secret)

## 商户身份冒用实测（本实例证否）
① 用导出的 64hex secret 对 epusdt 网关 POST /api/v1/order/create-transaction，三种 MD5 签名拼法（含 {"pid","amount","order_id","sign"}）全部 401 {"status_code":401,"message":"签名认证错误"} → 密钥在网关侧已失效或跨网关不匹配。
② 上游易支付网关 <IP>:9999 被 accept-drop 式静默墙（TCP 握手通、应用层零应答），拿不到 epay 程序指纹与商户端登录/提现面。
③ epusdt 网关根路径回 "hello epusdt, https://github.com/assimon/epusdt"，/admin → Not Found（管理面不可直接访问）。
④ 支付流水 137 条零 paid，结算主体/提现门槛/收款地址字段全空 → 结算落点不在业务库内。

## 判据口径
- "任一跳出现明文商户密钥" 在渠道配置侧成立（已导出 secret_key/pid/网关地址）
- 以商户身份查订单/发起提现 在网关侧不成立（401 + 上游被墙）——下游复用者别默认拿到 secret 就能下单，先小金额试探签名是否有效

## 失败常见原因
- 网关 401 签名认证错误：密钥已轮换/停用（看渠道 updated_at），或目标站只是记录了旧值
- 上游网关 connect 通但无应用层响应：accept-drop 静默墙，换出口 IP 或放弃该轴
- 本机有系统代理时 curl --noproxy '*' 直连网关，避免代理污染 401/超时判定