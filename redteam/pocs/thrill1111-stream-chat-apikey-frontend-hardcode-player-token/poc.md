# Stream Chat api_key 前端硬编码 + 玩家 JWT 可换 Stream user token（到达业务授权层但 role=user 无管理权限）

## 原理
目标站聊天子系统用 Stream Chat SaaS。前端 chunk 硬编码 app api_key（Stream 的 api_key 本身设计上是公开的，但配合它可精确定位生产 app 并直连 Stream 云 API）。任意玩家 JWT 可调目标站后端 /chat/v1/chat/token 换取 Stream 用户级 JWT（server-side 签发），带该 token + stream-auth-type: jwt 可直打 https://chat.stream-io-api.com/api/v2/*。请求能到达 Stream 的业务授权层（RBAC 判 role），普通用户 role=user 对 moderation/review_queue、moderation/configs 返回 403（角色不足，非 token 无效）——即拿到了"能过认证、卡在授权"的位置。

## 前置条件
1. 任意存活玩家账号 JWT（role=PLAYER；目标站有开放注册，注意 frozen_player 账号 JWT 会被吊销）。
2. curl_cffi chrome131（trust_env=False 直连），先 GET https://<主站>/ 过 Fastly 收 thrill-visitor-id，同 Session 再打 API（Fastly 穿透配方见同目标其他条目）。
3. api_key 从前端 chunk 抠：grep 前端 JS 里 stream 相关 baseURL / apiKey。

## 复现步骤（判据见各行末）
```python
# 1) 换 Stream token（判据：200 + {"jwt": "eyJhbGciOiJIUzI1NiIs9..."}，payload 含 user_id）
POST /chat/v1/chat/token HTTP/1.1
Host: api.<target>
Authorization: Bearer <player JWT>

# 2) 验 api_key 定位生产 app（判据：200 + app.name/<id>，placement 暴露云区域）
GET /api/v2/app?api_key=<API_KEY> HTTP/1.1
Host: chat.stream-io-api.com
Authorization: Bearer <stream jwt>
stream-auth-type: jwt

# 3) 探管理面（判据：403 带 "role 'user' is not allowed to perform action QueryModerationReviewQueue" —— 已过认证、卡在 RBAC）
POST /api/v2/moderation/review_queue?api_key=<API_KEY> HTTP/1.1
Host: chat.stream-io-api.com
Authorization: Bearer <stream jwt>
stream-auth-type: jwt
Content-Type: application/json

{}

# 4) configs 同理：403 ReadModerationConfig 不足
POST /api/v2/moderation/configs?api_key=<API_KEY> ...
```

前端依据（chunk 内明文）：
- `setBaseURL(this.options.baseURL||\`https://chat.stream-io-api.com\`)`
- `this.client.post(this.client.baseURL+\`/api/v2/moderation/review_queue\`)`

## 价值与下一步
- 低危信息泄露：确认生产 Stream app（id、placement/GCP 区域）、确认玩家 token 链路通畅。
- 可继续测的面：/api/v2 下其它非 moderation 端点（channels、users、query、settings），逐个试 role=user 是否有默认放行的；目标是找出 RBAC 配置松的端点，或社工/接管一个 admin/moderator 用户的 Stream token（后端换 token 接口按 user_id 签发，能否越权指定别的 user_id 值得测）。
- 如果拿到后台管理员 JWT（后端账号体系），换出的 Stream token 可能带 admin/moderator role，此时 review_queue/configs 应放行。

## 失败常见原因
- 401 "api_key not valid"：api_key 抄错/是别的 app 的 key（本例 USD 等候选 key 均 401，最终硬编码的那个才有效）。
- 401/无 jwt：玩家 JWT 过期或账号被 frozen_player 吊销，重新注册新号。
- 403 request_denied：没过 Fastly，用 curl_cffi chrome131 + 先访问主站拿 thrill-visitor-id 的同一 Session。
- 403 "not allowed to perform action"：token 有效但角色不足 —— 这不是失败，是本 finding 的定性结论（普通玩家到不了运营审核队列）。
- 本机有系统代理时 python 必须 requests/curl_cffi trust_env=False 或 curl --noproxy '*'，否则被本地代理污染。