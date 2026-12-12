# 988Pay/808Pay 系 mms 充值单「通道 vs 地址网络」错配

目标实例：https://p.yichuanguandao.com（同系换站只改 HOST）
入口：POST /api/v1/mms/front/usdt/recharge（经 /svc ECDH-HKDF+AES-GCM 信封，Authorization: Bearer <member token>）
配套只读面：POST /api/v1/mms/front/usdt/orders?page=1&limit=10&tradeType=1

## 结论
usdtType（通道）与 walletAddr（收款地址实际网络）不一致：
- 请求 usdtType="ERcontrol channel0"（ERC/EVM 语义）
- 响应 walletProto="ERcontrol channel0"、walletType="USDT"，但 walletAddr 是 TRON base58 地址
- 与 usdtType="TRcontrol channel0" 建出的单为同一个服务端常量地址
- 订单列表 receiveAddr 落库同一 TRON 地址

按订单指引在 ERC 网络付款的用户，资产会发往 TRON 地址而永久丢失；对所有选择 ERcontrol channel0 的账号一致复现。
地址由服务端常量派生、客户端不可篡改 → 不是地址劫持，属配置/映射缺陷（logic / low）。

## 前置条件
1. 本站会员 access_token（注册需解 WORD_IMAGE_CLICK 点选验证码；或已有有效会话）。
2. 出口 IP 与登录时一致（token 绑定出口 IP，换出口即 10004）。
3. 该账号近 60 分钟无未支付充值单。
4. /svc 加密客户端：直接复用 kb id=39499（988Pay 前端加密 API 逆向）里的 api988.js，
   `const {call}=require('./api988.js')`，把 HOST 改成目标域即可。不要重新手搓信封。

## 复现
### 1) ER 通道建单
POST /api/v1/mms/front/usdt/recharge
Headers: Authorization: Bearer <access_token>
Body:
{"usdtType":"ERcontrol channel0","rate":6.64,"amount":"188.64"}

响应（实测）:
HTTP 200
{"code":0,"msg":"操作成功","data":{
  "walletAddr":"TVznMfaJp1NUzq9SwTNLC5SQDr71fQ9jaf",
  "amount":1252.57,
  "orderNo":"RO2123323894558744576",
  "walletProto":"ERcontrol channel0",
  "walletType":"USDT",
  "uamount":188.64,
  "rate":6.64,
  "timeout":60}}

### 2) 订单回读（证明错误地址已持久化）
POST /api/v1/mms/front/usdt/orders?page=1&limit=10&tradeType=1
Body: {}

响应（实测）:
HTTP 200
{"code":0,"data":{"total":1,"data":[{
  "orderNo":"RO2123323894558744576",
  "utype":"ERcontrol channel0",
  "receiveAddr":"TVznMfaJp1NUzq9SwTNLC5SQDr71fQ9jaf",
  "uamount":188.64,
  "amount":1252.57,
  "status":"已受理"}]}}

### 3) 对照：TR 通道
POST /api/v1/mms/front/usdt/recharge
{"usdtType":"TRcontrol channel0","rate":6.64,"amount":"188.64"}
→ walletAddr / receiveAddr 为同一个 TVzn… TRON 地址；该地址在两个不同账号均出现。

## 判据
- walletProto / utype 含 "ERcontrol channel0"（EVM/ERC 语义），但 walletAddr / receiveAddr 匹配 `^T[1-9A-HJ-NP-Za-km-z]{33}$`（TRON base58）。
- 同一地址跨 ERcontrol / TRcontrol 两通道 + 跨账号出现 → 服务端常量派生，客户端不可控。
- 金额换算正常（uamount × rate ≈ amount），说明已走到下发地址环节，不是异常兜底。
- 反证：body 内改金额/尝试其他字段均不影响下发地址 → 非客户端可控，不构成地址劫持。

## 失败常见原因
- 401 / {"code":10004,"msg":"您未登录或登录已失效"}：token 失效，或出口 IP 与登录时不一致（token 绑 IP）。
- 提示存在未支付充值单：等满 60 分钟或先处理旧单。
- 10002 图形验证码二次验证失败：注册/登录时 WORD_IMAGE_CLICK captcha 未真解。
- 本机有 TUN/系统代理：必须直连（curl --noproxy '*'，node fetch 直连），否则代理页会造成假 200 / 假响应。

## 安全/合规
只登录自建账号、只建单不转账；不触发任何真实链上付款。