# 结论（negative）：hmac-digest 不能跨身份冒用

## 签发面
GET https://production.cash-api.aws.ether.fi/api/intercom/hmac-digest/{web|mobile}
头：Cookie: session_<uid>=<token> ; X-Active-User:<uid> ; X-Account-Id:<acc> ; X-Client-Platform: web
- 匿名 => 401 {"message":"Session required","error":"Unauthorized","statusCode":401} (70B)
- 同一身份重复调用 digest 完全一致（确定性）；不同身份不同；同一身份 web 与 mobile 不同（两套 HMAC 域）
- Cookie 有效但 X-Active-User 改成他人 => 401 {"code":"SESSION_INVALID","message":"Your session has ended… (error: 1258)"} (115B)
  => 会话与 X-Active-User 密码学绑定，没有“改头换他人 digest”的 oracle

## 消费面（唯一会校验的地方：web messenger）
POST https://api-iam.eu.intercom.io/messenger/web/ping
Content-Type: application/x-www-form-urlencoded
app_id=qk5kuu8r&v=3&g=5db41810f4d9761ae4a6ae9b88167608d3214337&platform=web&installation_type=Inline&installation_version=1&Idempotency-Key=<hex12>&internal=&is_intersection_booted=false&page_title=ether.fi&r=https://www.ether.fi/
&user_data={"email":"…","user_id":"…","user_hash":"<digest>","anonymous_id":""}

判别矩阵（实测）：
| user_hash | user_id | email | 结果 |
|---|---|---|---|
| A 的 digest | A 的 uid | A | 200 identity_verified=true, user.id=6af24af0… |
| A 的 digest | B 的 uid | B | 403 identity_verification_invalid_user_hash |
| A 的 digest | B 的 uid | A | 403 invalid（绑定看起来在 user_id） |
| A 的 digest | A 的 uid | B | 200 verified（email 不参与绑定） |
| 零值 64 hex | A 的 uid | A | 403 identity_verification_invalid_user_hash |
| 缺省 | A 的 uid | A | 403 identity_verification_missing_user_hash |

=> user_hash 必须与该 user_id 对应，跨身份必失败；字段确实被解析校验。

## mobile messenger 不消费 digest
POST https://<app_id>-android.mobile-messenger.eu.intercom.io/messenger/mobile/conversations/inbox
Basic qk5kuu8r:android_sdk-…，body {"app_id":…,"user":{"email":…},"device_id":…}
- user_hash 放 user 内 / 放顶层 / 零值 / 他人 digest：全部 200 且字节长度与“不带 hash”完全一致 => 字段被忽略
- 既有的 hmac 字段实验同样四态一致（200/13045）
- mobile 的 /conversations/{id} 对非属主统一 404 not_found（按 id 读他人会话不可行）

## 归因
mobile 侧可凭邮箱读支持会话的原因是该工作区 identity_verification_enabled=false（配置缺失），不是 digest 可伪造；不要把它记成“digest 冒用”。若日后 identity verification 打开，可再用本矩阵复测。

## 攻击者可用性
无。除非拿到该用户自己的 hmac-digest（需其会话），否则无法通过 user_hash 通道冒充。