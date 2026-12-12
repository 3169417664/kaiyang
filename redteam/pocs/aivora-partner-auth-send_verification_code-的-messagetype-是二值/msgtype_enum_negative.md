# 结论（负面情报，勿重复投入）

端点：`POST /partners/api/auth/send_verification_code`（免 42B JWT 门）
上游两分支（均服务端硬编码，客户端不可改写主机与路径）：
- `messageType=EMAIL` → email-gateway:8080/send/custom（收件人 = account 原样，见 finding#60833）
- `messageType=SMS` + `countryCode` → http://sms-gateway:8080/v1/smsSend（404 原文拼进 500 信封，200/122B/sha1 31dfe005）

# 本轮验证（13 枪，2026-11-09）
固定体：
```json
{"account":"<自控 mail.tm 箱>","password":"<sha256>","verificationType":"LoginCodeValidate","language":"en_US","countryCode":"86","mobile":"10000000000","messageType":"<X>"}
```
载体：`curl --socks4a 72.194.42.156:4145 --resolve ws.aivora.com:443:104.166.162.40 -H 'Host: ws.aivora.com' -H 'X-Forwarded-Host: api.aivora.com' -H 'platform: ANDROID' --data-binary @body.json https://ws.aivora.com/partners/api/auth/send_verification_code`

结果：
- EMAIL → 200 / 35B / sha1 c7c59123a7c5846b472947e3d9d4ff03e6d6cb36
- SMS → 200 / 122B / sha1 31dfe00559ae74a408393d6fdb998b495ac7ed1b
- SMS_LOGIN、WECHAT、LINE、VIBER、APP、MESSAGE、Sms、TELEGRAM → 200 / 389–395B，体：
```json
{"msg":"The request data cannot be read...","code":500,"detailMsg":"JSON parse error: Cannot deserialize value of type `com.ruoyi.common.core.enums.MessageType` from String \"<X>\": not one of the values accepted for Enum class: [SMS, EMAIL]"}
```
- `"SMS "`（尾随空格）→ 被 trim 归一为 SMS 分支，200/122B 同锚（非新分支），说明该 DTO 层对字符串做 trim、且大小写敏感（`Sms` 被拒）。

# 判据与证伪
服务端自己在错误里给出枚举全集 `[SMS, EMAIL]`，请求未进 handler ⇒ 不存在第三/第四个内网 gateway，也不存在可经该字段路由的任意 host:port。
若将来任一取值被接受且回显不同于上述两个 host:port 的目的地（或枚举全集出现第三个值），本结论失效。

# 历史（避免重复）
该维此前已被 intent #60380（25 枪：EMAIL/WHATSAPP/TELEGRAM/PUSH/VOICE/GOOGLE/APPLE/UNKNOWN/空串/sms/省略）与 #60782（同款 Jackson 回显）覆盖，本轮仅补 6 个未覆盖候选 + 2 边界并复证两锚。messageType 维至此关闭。