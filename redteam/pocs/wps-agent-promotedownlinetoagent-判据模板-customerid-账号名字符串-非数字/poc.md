## 前置（自建号三步，同族通用）
1) GET /wps/session/key/rsa?t=<ms> 取当轮 RSA 模数（hex ≥128 字符）
2) 信封：header `Encryption: <RSA(DES密钥反转串)>` + body `{"value":"<DES(JSON明文)>"}`（enc_mod2.js / wps_client.js --encrypt）
3) PUT /wps/agent/promoteDownlineToAgent，Content-Type: application/x-www-form-urlencoded，
   body `customerId=<目标账号名字符串>`，headers: Authorization:<token> + Merchant:<tenant> + ModuleId:AGENTPROMOTE3 + X-Gateway-Version:1

## 判据（真实分叉，非统一兜底）
- customerId 填【账号名字符串】（前端调用点传 customerName，Jersey Form 绑定，非数字 id）：
  - 杜撰名 → 400/98B `data_not_found`(#900)：查无此名
  - 存在但非会话主体直属下线 → 400/98B `agent.not.direct.downline`(#301)
  - 只有「会话主体的直属下线」才可能 200 success 并翻转 type/toUpline
- customerId 填【数字 id】→ 恒 400/102B #900（字段语义结构性错位，勿把 #900 当「无此用户」）
- POST 方法 → 500/111B #459 http_method_not_support（x-module-id 空）
- 尾斜杠 → 400/128B #543 function.not.available（x-module-id 空，壳 handler，与 fact 9225 一致）
- JSON 体 → 400/177B Jersey `Can not deserialize instance of java.util.ArrayList out of VALUE_STRING token [Source: ...BehaviorRequestWrapper$1@...]`（证明信封闸已穿、达绑定层）

## 会话判定口径
登录响应的 `type:1` 不是代理标志；代理属性一律以 GET /wps/member/info 的 `type`/`toUpline` 为准（普通会员恒 0/0）。

## 绑定前置（实测证否，勿重走）
- 注册链 GET /wps/system/setting/register：recommenderId.enabled=false、affiliateCode.enabled=false、referralCode 字段缺失；带 referralCode=<上游账号> 注册成功但 toUpline 恒 0 —— 注册不能把账号绑成任意会员的下线
- POST /wps/agent/downline（AGEREGDOWN3）→ #370 agent.illegal.err「无法创建下级，请联系客服」（fact 12664）
- ⇒「直属下线」只能由客服/后台授予；普通会员自提升代理（水平/垂直提权）此路不通，属业务层身份前置而非被墙