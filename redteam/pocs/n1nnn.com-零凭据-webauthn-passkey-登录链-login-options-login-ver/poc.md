# n1nnn.com /api/auth/biometrics/* 零凭据面实测结论（阴性）

## 白名单边界（8/8 对照，固定）
| 端点 | 零凭据结果 |
|---|---|
| POST /api/auth/biometrics/login/options | **穿门**（抵达 handler）→ 恒 400/142B code:500 |
| POST /api/auth/biometrics/login/verify  | **穿门**（抵达 handler）→ 字段级校验可观测 |
| POST register/options、register/options2、register/verify、register/verify2、login/verifyLogin、login/biometricStatus、login/biometricSwitch、login/optionsByAccount | 全部 200/122B {"code":401,"message":"Yêu cầu không được phép hoặc thông tin đăng nhập đã hết hạn"} |

## login/options：零分叉
所有 body（{}、{username}、{account}、{phone}、{loginJson:"{}"}、{rawId}、{content:"{}"}、无 body、x-www-form-urlencoded、query）、
所有头（client-type∈{app,android,ios,pc,h5}、tenant∈{kc531-100,100,kc531,1}、langue∈{vi,en}、?client-type=h5）
→ 恒定 `HTTP 400 / 142B {"code":500,"traceId":"...","message":"Máy chủ đang bận, vui lòng thử lại sau![NNNNNNN]","data":null,"succeed":false}`
仅 traceId 与随机后缀变化。无 publicKeyCredentialRequestOptions、无 challenge、无 allowCredentials ⇒ 无账号枚举 oracle。

## login/verify：字段名与解析层
后端字段名 = **loginJson**（前端 vendor-3 的 `k()` 产出 `{loginJson: JSON.stringify(credential)}`，credential 顶层 id/rawId/type + response{clientDataJSON,authenticatorData,signature,userHandle}，全 base64url 无 padding）。

```
{}                        -> 200 / 129B  {"code":10000,"message":"đối số \"nội dung\" là null"}
{"content":"{}"}          -> 200 / 129B  code:10000
{"data":""}               -> 200 / 129B  code:10000
{"credential":"{}"}       -> 200 / 129B  code:10000
{"assert":"{}"}           -> 200 / 129B  code:10000
{"loginJson":[]}          -> 200 / 129B  code:10000
{"loginJson":{}}          -> 200 / 129B  code:10000
{"loginJson": <任意非空>} -> 400 / 142B  {"code":500,"message":"Máy chủ đang bận..."}
   （"{}" / not-json 串 / 完整 credential JSON 串 / "null" / 123 / true / base64 / 4000 字符 / form 编码 全部同）
```
⇒ 只有 `loginJson` 能把响应从 10000 推到 500，证明 handler 确实解析该字段；但解析后立即落兜底，**验签层（signature / challenge / origin / authenticatorData）从未被触达**，无法判断验到哪一层（该维度在本租户不可测）。

## 假阴性排除（三态对照，必读）
- 同路径 **GET** → `405 / 158B {"code":405,"message":"Phương thức yêu cầu hiện tại không được hỗ trợ[98753968]"}` + traceId ⇒ handler 真实存在、已进 Spring 业务层，不是 WAF 伪造响应。
- 同族 **POST register/options** → `200/122B code:401` ⇒ 401 认证门仍在工作，500 不是全局拦截层。
- 同后端 **POST /api/auth/telegram/sign_in** `{"telegramInitData":"x"}` → `200/140B code:10012『TelegramInitData không được để trống』` ⇒ 服务端整体不"忙"，业务 handler 可返回字段级校验码。
⇒ `code:500「Máy chủ đang bận」` 是该 biometrics handler 的**功能关闭兜底**，不是 tarpit / 统一拦截 / 载荷触发。

## 根因
`GET /api/config/system`（零凭据 200，4490B）：
```json
"thirdLoginInfo": "{\"whetherOpen\":1,\"google\":0,\"facebook\":0,\"line\":0,\"telegram\":0,\"biometrics\":0,\"defined\":0}"
```
`biometrics = 0` ⇒ 该租户（kc531-100）生物识别登录开关服务端关闭。

## 复用要点
1. 本链**不必重跑**，除非观察到 biometrics 开关被打开（重新 GET /api/config/system 比对 thirdLoginInfo.biometrics）。
2. 负向基线：见到 `400/142B {"code":500,"message":"Máy chủ đang bận"}` 先怀疑"功能关闭"，而不是"我的载荷被拦"——用同 handler 的 GET（405+traceId）与同后端其它业务 handler（能回字段级错误码）做三态对照即可区分。
3. 同端点零凭据可读的运营开关面（值得单独跟进）：`isEnableRecharge=0`（充值关闭，是"伪造入金闭环验证"的硬前置）、`enableGeetest=false`（与 v3 认证链恒返 20003 矛盾）、`smsSwitch=0`、`emailSwitch=0`、`smsFindPwdSwitch=1`、`mobileRegistryInfo={"whetherOpen":0}`、`customerUrl`（含 key 参数的第三方客服域）。