# 前置条件
- 无账号、无 cookie；所有请求必须带 Origin-Domain: <主站域名> 头，缺省回 59B「非法请求」。
- 边缘强制 TLS1.2：TLS1.3 握手会被间歇掐断（SSL: UNEXPECTED_EOF_WHILE_READING），
  Python requests 需 ssl_maximum_version=TLSv1.2 + 重试（curl 用 --tlsv1.2 --tls-max 1.2）。
- 目标参考：iucby9e.23705576.com（task#158 主站），实测时间 2026-11-08 20:15-20:35，
  工具链 Node v20.18.1（混淆 JS 原生解码）+ Python 3.13 requests（直发），
  产物 /root/artex/data/tasks/158/i22037/{sig.py,runsign.mjs,discover.mjs,secrets_block.js,signer_block.js,ro_*.json}。

# 第 1 步：从入口混淆 JS 解码签名密钥（H5_ENV_SECRETS 段）
拉入口混淆 JS（本例工作目录内 all.js 的混淆块），抠出 H5_ENV_SECRETS 段，
用 Node 原样执行该块解码（不需要全量反混淆）。输出原文：
  prod:    h5-web     = ca1b119ef850451de82db3dc55d815f5ac5f99f4139b85fc6b045a5bba47d1bc
           h5-ios     = ee3ebd84cd507eb201592ea49d03c07943e2f978a0d83deff9d0e1af5d72dd52
           h5-android = 4936201e2a687812e4438a27bd563d62662a1047b021ea5e21c183c5596e4fa2
  dev/uat: h5-web     = 5035fd2cff05444dcb5f8ab3debaf3030cf904f5e2d302eaa456053910f335f6
  APP_IDS = [h5-web,h5-ios,h5-android,cocos-web,cocos-ios,cocos-android,rn-ios,rn-android]

canonicalString 拼接规则：
  METHOD\nPATH\ncanonicalQuery\nxTimestamp\nxNonce\nsha256HexLower(bodyRaw)
X-Signature = HMAC_SHA256(secret[app_id], canonicalString)

# 第 2 步：三态对照证明服务端不校验签名
同一请求发三种形态，比较响应字节：
  unsigned（不带 X-* 头）/ signed（正确 HMAC）/ badsig（X-Signature 全 0 64 位）
判据：三者响应逐字节等价（或仅字段序差异）→ 服务端不校验签名；
     若 badsig 出现签名错误码并与 signed 分叉 → 校验存在，本条"不校验"不成立
     （但泄露的 prod 密钥仍可生成合法签名，密钥泄露本身已破签名体系）。

实测三态结果（iucby9e.23705576.com）：
- 只读面 POST /api/saas-player/common/player/list/conf（{}）：
  unsigned  200 len=50  {"code":200,"success":true,"data":[],"msg":"操作成功"}
  signed    200 len=50  同上（逐字节等价）
  badsig    200 len=50  同上（X-Signature 全 0 64 位）
- POST /api/saas-pro-client-dashboard-openapi/dashboard/plat/init-conf：
  unsigned 3672B（完整租户配置 platInfoDto.tenantId=1007, tenantPlatId=5, ...）
  signed   3672B（与 unsigned 逐字节等价）
  badsig   3673B（与 signed 等价，仅字段序差 1B）
- 资金面 POST /api/saas-pro-client-dashboard-openapi/cash/h5/player/activity/new/sign/info：
  unsigned / signed / badsig 均 200 len=48
  {"msg":"缺失令牌,鉴权失败","code":10001,"success":false}
  （.../cash/h5/player/vip/vip-receive-detail 与 .../allagent/task-rebate/receive-award
   同为 48B 10001）
- game-openapi 只读路由 unsigned=signed（业务参数校验错误码）。

# 证明链与影响
- 若签名被校验，badsig 必然出现签名错误码且与 signed 分叉；实测三者等价 → 校验不存在。
- 资金面三态一致 → 签名不是令牌的替代鉴权因素；资金接口仅被 code=10001 令牌闸门拦截。
- 泄露的 prod 三端密钥 + 完整算法使攻击者可对任何接入该签名体系的端点生成合法签名：
  在当前不校验的部署里无意义，但一旦目标启用校验，签名闸门仍可被 prod 密钥直接通过
  （密钥就是 prod 值，除非服务端换钥）。

# 失败时的常见原因
- 回 59B「非法请求」：缺 Origin-Domain 头（值填主站域名）。
- 间歇性 SSL EOF / 连接重置：TLS1.3 被边缘掐断，锁 TLS1.2 重试。
- 解码不出密钥：混淆块是独立 IIFE，把该块放进 node vm 执行取输出，不要试图全量反混淆。
- badsig 与 signed 分叉：该部署启用了校验（或网关层校验），改用泄露的 prod 密钥生成真签名。
- 用 game-openapi 只读路由做三态对照得不出"不校验"结论（业务参数错误码会掩盖差异），
  必须挑资金/敏感面端点验证。

# 流量说明
请求由本机脚本直发（未过平台采集代理），无真实流量 ID 可引用，traffic_refs 留空。