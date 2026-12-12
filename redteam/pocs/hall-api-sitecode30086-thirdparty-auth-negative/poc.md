# siteCode=30086 第三方认证面阴性口径（可直接复用判据）

## 前置
- 匿名 GET /hall/api/gohal/getSysInfo?os_type=4（头 siteCode:30086、currency:USDT、language:zh、platformType:5、domain:72vip1.com）
- data.token = b2e3d672-9d88-47a7-81b4-9d7ffc62054f（公开 staticToken）→ k1=46233ef7d5e864a0
- 所有 POST：x-data-mode:chipher、token:staticToken、x-version:9、os_type:4、device:<uuid>、
  body=base64(AES-128-CBC(k1, IV=5421698523412578, ZeroPad(JSON)))

## 关键配置（决定此路是否可用）
```
data.telegram = {"status":1,"app_id":""}      # 唯一开启的第三方，但 bot/app 未配置
data.facebook/google/line/zalo status = 0
data.thirdPartyRegister = {inviteCode:0,phone:0,email:0,realName:0,...}
data.register_phone_switch = 0
```
仅当 telegram.app_id 非空时才值得继续测；app_id 为空时一律在配置层失败。

## 实测结果（每条 1 次、串行）
| 请求 | 响应 |
|---|---|
| thirdPartyLogin + requester_type=9 + access_token="" | 2006 `access_token为必填字段` |
| thirdPartyLogin + rt=9 + access_token=garbage / 无hash / hash=64*"a" / user.id=694289398 或 889862416 | 恒 `{"code":1107,"msg":"账号不存在","extra":{"prompt":1}}`（内容无关） |
| thirdPartyLogin + rt=7 + 任意 JSON/querystring/64hex hash | 恒 `{"code":2005,"msg":"操作失败(error : <hex>)"}` |
| thirdPartyLogin + rt=2 | `1044/1045 读取绑定三方配置失败` |
| thirdPartyLogin + rt=3/10/19/0/省略 | 2005 或 1044 |
| thirdPartyRegister(+%0a，含 validatePassed=1/id/thirdAccount) rt=9 | 2006 参数异常 |
| thirdPartyRegister rt=7 | 2005 |
| POST /api/member/register%0a + access_token + thirdParty:true + rt7/9 | 与 baseline 相同 `1124 cff289689d0273ca771b5c1ef63dc8db`（不绕 geetest4） |
| temporaryAccountLogin（kb#13437 全 DTO，换 os/clientType/fromClub/agent_*） | 恒 `{"code":1335,"msg":"不符合临时账号要求"}`（功能关闭，非“同设备二次”） |
| v2/user/temporary/upgrade（guest 会话） | 2006 账号异常 |
| agent/login（admin/694289398 + 错口令；+validatePassed:1/loginValidatePassed:1） | 恒 1124 同一 captcha_id |
| user/security/thirdUser/bindList（guest） | 2006 账号异常 |
| auth/telegram/login（chipher 空体） | 1247 安全配置有更新，请再次操作 |
| fastRegister | 2006 `phone为必填字段` → 补 phone 后 `手机号码格式错误` |

## 判据
- 1107 对任意输入都相同 ⇒ 是配置前置失败，**不是**验签通过后的“未绑定”；不要把它当 oracle。
- 只要 register 侧仍是 1124，第三方 token 不能作为绕过人机验证的手段。
- 1335 出现即说明本户临时账号关闭，换参数无用。

## 翻盘条件（若换租户）
同平台若某白标租户 `telegram.app_id` 非空，用伪造 initData 重测：
若回 1365/1361（进入绑定查询）或 code=1 + session_key/jwt_token，则验签绕过成立。