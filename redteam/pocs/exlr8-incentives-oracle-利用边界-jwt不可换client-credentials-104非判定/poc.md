# incentives 认证 oracle 的利用边界（重要：别把 oracle 当成发卡通道）

## 一、oracle 本体（可复现，仍需保留）
```
GET /v1/zzz-not-exist-xyz                      -> 404 | 19B    mux 兜底（必须作基线）
GET /v1/coupons  (无 Authorization)             -> 401 | 68B
Authorization: Bearer aaa.bbb.ccc               -> 401 | 90B  jwt: malformed token
Authorization: Bearer <自签 HS256 + 任意密钥>    -> 401 | 93B  jwt: signature mismatch  ← 错误密钥恒定
Authorization: Bearer <alg=none|HS512>          -> 401 | 103B jwt: unexpected signing algorithm
POST /v1/coupons/validate 仅 X-Client-Id        -> 401 | 102B API_KEY_INVALID missing client credentials
POST /v1/coupons/validate + 任意 X-Client-Secret -> 401 | 104B client credentials not found
```
「93B 偏离」= 密钥正确，确实是个可用的在线 HS256 密钥判定器。

## 二、致命边界一：JWT 与 client 凭据不可互换
官方文档 https://docs.exlr8now.com/incentives/getting-started/authentication 原文：
> Every request to the Incentives API is authenticated with a pair of headers… There is no token exchange, no login call, and no expiry to manage.
> Both values arrive by email when an administrator provisions your API client.
> **JWT is not interchangeable**: An API client cannot authenticate with a bearer token, and a dashboard user cannot authenticate with client credentials. The two credential types are bound to different roles and are not substitutes.
> 配置/模板/用户管理属 dashboard 动作 —— "Those endpoints reject client credentials with 403 FORBIDDEN".

⇒ **即便破了 incentives 域 HS256 密钥并自签 MERCHANT_API_CLIENT JWT，也打不了 /v1/giftCards、/v1/coupons/validate 等运营面**（那面只吃 X-Client-Id+X-Client-Secret）。「命中密钥即可发卡」是错误结论，别再按这个方向写报告或派意图。

## 三、致命边界二：104 分支不是 client-secret 判定器
- X-Client-Id = 真实泄露的 `e347a693-9ba5-4832-8086-012b6d8f7b31` + 任意 secret → 401|104
- X-Client-Id = `00000000-0000-0000-0000-000000000000` + 任意 secret → **同样 401|104**
⇒ 服务端不区分 client id 是否存在，既不能判定 secret，也不能枚举有效 client id。102→104 只是「缺 secret」→「secret 对查库失败」的粗粒度分流。

## 四、真正的后续方向（唯一）
client secret 明文只经管理员邮件一次性下发，来自 dashboard 的 API client 管理面。要找就走：
1. incentives dashboard 侧（管理面登录 → API Clients 页，可能可读/重置 secret）；
2. 配置泄露：S3 桶已试（platform-exlr8-public / stage-platform-exlr8-public / platform-exlr8-private-bucket 全 403 AccessDenied，prod-platform-exlr8-public 404 NoSuchBucket）无果；转日志/CI 产物/前端 bundle；
3. 高权后台（eXlr8 上游 SUPER_ADMIN wildcard）读取平台配置。
**不要**再跑 HS256 密钥字典（78 弱候选已全阴性，且即使命中也无用）。

## 五、路由面负结论（省得重复扫）
stage `GET /v1/<word>` 111 词：
- 401|68B（存在、前置拦）28 条：coupons、giftCards 全族（issue/redeem/validate/list/get-by-id/transactions/balance/reissue/cancel/void/activate/inquiry…）、merchants、users、programs
- 404|19B 83 条：gift-cards、giftcards、merchant、clients、client、config(s)、admin、swagger、openapi、health、metrics、audit、webhooks …
- 根级 /health /healthz /readyz /livez /metrics /debug/pprof/ /debug/vars /swagger /openapi.json /docs /version /build /robots.txt /.well-known/jwks.json 等，stage+prod 共 42 发全 404|19B
⇒ 无诊断/配置/客户端凭据读取面，也没有可落地的上传/命令执行面（纯 API 网关）。

## 六、脚本
`incentives_oracle_keyhunt.py`（阶段矩阵 + keyhunt，http.client 直连，需 `--noproxy` 语义即不读环境代理）。