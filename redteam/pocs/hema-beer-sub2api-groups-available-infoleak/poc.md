# GET /api/v1/groups/available — 真实分组 id 泄露（sub2api fork）

## 前置
任意注册账号（register 无验证码、不限速）拿 user JWT。

## 请求
GET /api/v1/groups/available
Authorization: Bearer <user JWT>

## 判据
200 + 组列表 JSON（含 id、name、计费模型、is_exclusive、rate_multiplier）。hema.beer 实测返回组 id **8/41/42/43/44/45**，对应 DeepSeek V4.1 Flash / Claude Fable 5.1 / GPT 6 Astra / GLM 5.3flashx / Kimi K3.1 Pro Highspeed / Qwen 3.8 Max，全 standard 计费、is_exclusive=false、无日限额、rate_multiplier 0.6-0.7。

## 用途
1. 后续 POST /api/v1/keys 的 group_id 直接用这里的真实 id（猜 0-5/10/100 全是 404 GROUP_NOT_FOUND，会误判"无组可塞"）。
2. 组信息本身可用于模型路由/成本评估。

## 注意
组可写不等于计费绕过：带组 key 打 /v1/chat/completions 仍 403 INSUFFICIENT_BALANCE（余额门在组路由之前的中间件，见 id 522 收口）。

## 失败常见原因
- 401：JWT 过期，用 /api/v1/auth/refresh 换新。
- 429：站点限速紧，拉长间隔。