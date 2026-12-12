## 漏洞定性
主站同后端网关 /hall/api/yuebao/getSetting 在零凭据（公开游客静态 token）的 chipher 信道下，POST 空 body 即受理 code:1，回吐完整「利息宝（金币理财）」运营配置（利率体系、结算周期、最低存入、开关、规则文案、配置记录 id）。同一 yuebao 服务内玩家态端点 index 被试玩门拦（code:-2），而 getSetting/profitCount/profitRecord 零门受理 → 服务内门挂载不一致，属运营配置面信息暴露。

## 前置条件
- 公开游客静态 token（前端兜底值，无需账号）。
- chipher 信道密钥：K1 = md5(token+md5(token)).slice(2,18)，IV = "5421698523412578"；content-type: text/plain，x-data-mode: chipher。
- 25-header 设备指纹集（x-object-id/platformType/siteCode/device/domain 等）。
- body = base64(AES-128-CBC(K1, IV, PKCS7)("{}"))。

## 复现
POST /hall/api/yuebao/getSetting HTTP/1.1
Host: <api_domain>
content-type: text/plain
x-data-mode: chipher
siteCode: <siteCode>
platformType: 5
token: <公开游客静态 token>
device: <设备 UUID>
domain: <主站域名>
（其余 17 个设备指纹头随前端下发）
body: chipher 加密的空 JSON

判据：HTTP 200 + 解密后 {"code":1,...,"data":{...完整运营配置...}}

## 对照
1) 同服务 /hall/api/yuebao/index → 200/133B {"code":-2,"msg":"Trial account has no privileges..."}（同服务内门挂载不一致）。
2) 前缀对照 /hall/api/gameCenter/yuebao/getSetting → 404/9B Not Found（证明 yuebao 是独立前缀，排除伪造 200 与误配；静态依据来自前端 chunk 调用点 url:`/api/yuebao/getSetting` + baseURL=/hall）。

## 失败常见原因
- 41020/参数异常：语态错（该 handler 声明 chipher，密文体才被消费）或 body 未按 K1/IV 正确加密。
- 401/无响应：随机假 token 被网关拦；需用站点公开下发的游客静态 token。
- device/domain 头缺失：设备指纹门会拦（保持完整头族）。

## 影响边界
零凭据可读站点级运营配置（利率/结算/开关/规则/id），属运营配置面信息暴露，非个体资金/会员数据。证伪条件：若端点改挂身份门（回 code:-2/41050）或改为共享模板则本条作废；若取得真实会员会话后回吐非零个体收益数据则升级。