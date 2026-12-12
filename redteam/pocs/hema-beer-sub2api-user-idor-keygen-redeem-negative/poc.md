# hema.beer (sub2api fork 0.2.20-hema.1) keys 接口字段面/IDOR/group_id/redeem/订阅面 阴性收口

前置：任意注册账号（无验证码、register 不限速）拿 user JWT。

## 字段面（POST/PUT /api/v1/keys）
- 客户端可控落库：quota、rate_limit_5h/1d/7d（999999 原样落库）、expires_in_days（→expires_at 落库）。均为"用户自限"字段，收紧/放宽都不产生访问控制验证收益。
- status 不可控：POST 塞 "disabled" 被忽略，恒 active。
- 负数统一 400 "numeric limits must be finite and non-negative"。
- 判据：POST /api/v1/keys {"name":"x","quota":888888,"rate_limit_5h":999999} → 200 且两值原样回显。
- 余额门：quota=888888 的 key 打 POST /v1/chat/completions → 403 INSUFFICIENT_BALANCE，key 级 quota 不绕账号余额门。

## group_id 实测补全（2026-11-11 01:00-01:05，finding#180，修正早前"全 404"结论）
早前测试 group_id ∈ {-1,0,1..5,10,100,...} 全 404 GROUP_NOT_FOUND，曾误判"组校验生效无组可塞"。实际是**没猜中 id**：
- GET /api/v1/groups/available（user JWT）→ 200，泄露真实组 id：**8/41/42/43/44/45**（DeepSeek V4.1 Flash、Claude Fable 5.1、GPT 6 Astra、GLM 5.3flashx、Kimi K3.1 Pro Highspeed、Qwen 3.8 Max），全 standard 计费、is_exclusive=false、无日限额，rate_multiplier 0.6-0.7。
- POST /api/v1/keys {"name":"g8","group_id":8,"quota":100} → 200，group_id 原样落库（普通用户可把 key 指向任意公开组；41/42 同样落库）。
- 但带组 key 打 POST /v1/chat/completions {"model":"deepseek-chat","messages":[{"role":"user","content":"hi"}]} → **全部 403 {"code":"INSUFFICIENT_BALANCE"}**（实测 3 组 8/41/42 全 403）。
- 结论：余额门是转发前的统一中间件，组切换不改计费入口，group 线索不产生「有余额 key」。
- 证伪条件：任一组的 key 在账号 balance=0 时返回 200 completion，则本结论不成立。

## key 资源 IDOR 阴性
- PUT/DELETE /api/v1/keys/<他人id> → 403 {"reason":"INSUFFICIENT_PERMISSIONS"}（归属过滤有效）。
- GET 他人 key id：404 API_KEY_NOT_FOUND。
- query/body user_id 均被服务端忽略，恒返回/操作本人资源。

## redeem 枚举阴
- /api/v1/redeem 域派生码字典 24 变体全 404 REDEEM_CODE_NOT_FOUND。

## 订阅/试用/免费额度面（finding#180 补充，全阴）
- GET /api/v1/subscriptions → 200 data:[]（空）。
- POST /api/v1/subscriptions（3 种 body）→ 404 未注册。
- GET /api/v1/payment/plans → 200 空数组。
- /api/v1/user/plans、/api/v1/trial、/api/v1/user/orders → 404。
- 无任何试用/免费额度入账面。

## 结论
keys 接口全部客户端可控字段（含真实 group_id）均不能绕过 /v1/* 的 INSUFFICIENT_BALANCE 余额门，订阅/试用面无入账路径，不构成获取有余额 key 的路径。余额获取仅剩三条业务路径：真实付款（易支付 cdnhk.33zn.com，验签已修）、管理员调账、邀请付费用户返利——均无参数篡改面。

## 失败常见原因
- 早期 group_id 测试全 404 是 id 没猜中——同类目标先打 /api/v1/groups/available 拿真实组 id 再测，别用 0-5/10/100 这种猜值。
- 站点限速极紧（429）时拉长重试间隔，或用 /api/v1/auth/refresh 换 token（见 #526）。