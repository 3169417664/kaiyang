# sub2api 用户态渠道泄露面：访问控制验证（负面收口）

## 前置条件
- 目标为 sub2api 系（fork 可）。指纹：GET /api/v1/settings/public、前端 bundle 含 sub2api 字样。
- 已注册普通用户账号（若 registration_enabled=true 且 email_verify_enabled=false，POST /api/v1/auth/register 即得 role=user JWT，无验证码/邮箱验证）。
- 必须带浏览器 UA（如 Chrome/131），不带 X-Forwarded-For（触发 CDN _guard 456）。

## 请求与判据
1) `GET /api/v1/admin/channels`、`GET /api/v1/admin/channels/groups`，`Authorization: Bearer <user JWT>`
   → HTTP 403 `{"code":"FORBIDDEN","message":"Admin access required"}` = 认证通过但 RBAC 拦截，admin 组不向 user 角色暴露。此 403 证明路由存在且被角色闸拦截（区别于 401）。
2) `GET /api/v1/user/channels`、`/api/v1/channels`、`/api/v1/channels/models`、`/api/v1/user/models`、`/api/v1/models`、`/api/v1/user/keys`（同一 JWT）
   → gin 18B `404 page not found` = 路由不存在，无用户级渠道回显面（套用 KB gin 路由存在性 oracle）。
3) `GET /api/v1/keys`（同一 JWT）
   → HTTP 200 `{"code":0,...,"data":{"items":[],"total":0,...}}` = 端点存在，但只回当前用户自己的 API key 列表，无 channel/上游 api_key/sk- 字段。

## 证伪条件
若存在可用的用户级渠道回显路径，上述端点中至少一个应返回 200 且 body 含 channel/api_key/sk- 字段；实测无一命中 → 该路线收口为阴性。

## 失败时的常见原因
- 401 而非 403：JWT 失效/未带 → 重新登录或注册刷新 token。
- 403 但 body 是 WAF 拦截页（如宝塔 403|1200）：那是前置 WAF，不是 RBAC，换编码/Referer 复测。
- 看到用户级渠道 200 但 items 为空列表：先自建 key/渠道再判字段，不要误判为无泄露。

## 原始请求
GET /api/v1/admin/channels
Authorization: Bearer <user JWT (user_id=1105, role=user)>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) ... Chrome/131.0.0.0 Safari/537.36
→ HTTP 403 {"code":"FORBIDDEN","message":"Admin access required"}