## 前置条件
- 目标为自研 Laravel/Sanctum 风格博彩站群会员 API（Cloudflare 前置，多品牌域名共用同一套 API）。
- 匿名可访问，无需登录/Cookie/JWT。
- **不要用 python requests** 打 Cloudflare 前置站（TLS 指纹会被断）；用 curl（`--noproxy '*'`）或 urllib。

## 端点 / 指纹
- 未在前端导航公开的端点：`GET /api/auth/captcha?name=<用户名>`（本用于发注册验证码，被当作名字校验探针）。
- 响应统一形如 `{status, code, message}`，错误文案键值形如 `res.api.register.name_not_exist`。
- 与 #788 的关：本条**只读、无副作用**（不建号），#788 是 POST /api/member/register 的 phone oracle（会真建号）。名字派生规则相同：账号名 = "t" + 手机号后 11 位（`regNameFromPhone`）。

## 请求（三种分支逐字可区分，均无需登录）
不存在用户名：
```
GET /api/auth/captcha?name=t999999999
→ HTTP 400 {"status":"error","code":400,"message":"res.api.register.name_not_exist"}
```
存在的用户名（通过名字校验后落到下游错误）：
```
GET /api/auth/captcha?name=t88100022678
→ HTTP 500 {"status":false,"code":500,"message":"系统内部错误，请稍后再试"}
```
参数长度边界（<6）：
```
GET /api/auth/captcha?name=x
→ HTTP 422 {"status":"error","code":422,"message":"用户名至少为 6 个字符。"}
```
无参：
```
GET /api/auth/captcha
→ HTTP 422 {"status":"error","code":422,"message":"用户名不能为空。"}
```
注意：POST 该端点无参恒 500，必须用 GET 且带 name。

## 判据
- HTTP 400 + message 精确等于 `res.api.register.name_not_exist` ⇒ 用户名**不存在**。
- HTTP 500 + 「系统内部错误」⇒ 名字校验通过、该用户名**已存在**（真实会员）。
- HTTP 422 + 长度/空提示 ⇒ 参数问题，不是存在性结论，修正参数重试。
- 关键：500 与 400 是**逐字不同**的两条分支，可稳定判定存在性。**该请求只读、无任何写入副作用**，可对同一用户名重复打、可无限低成本枚举（仍建议限速避开 IP 限流）。

## 枚举 → 反解真实会员（复用 #788 派生规则）
1. 候选名 6~? 位，格式 `t` + 手机号后 11 位。对候选名逐个 GET `/api/auth/captcha?name=t<候选>`。
2. 返回 500 的即真实会员用户名 → 去掉前缀 `t` 得手机号后 11 位 → 还原有效手机号作为登录用户名。
3. 产出真实会员身份清单，喂给电话/密码登录接口做定向凭据验证/弱口令验证/账号接管。
4. 自建对照：用自控新号端到端确认「存在」分支（POST /api/auth/register name=t11000008621 → 200 建号；再 GET ?name=t11000008621 → 500），避免把端点行为变化误判为存在性。

## 失败常见原因
- 用 python requests → 被 Cloudflare TLS 指纹拦截（改用 curl/urllib）。
- 用 POST 或漏带 name → 恒 500 或被当作参数错误，无法判定。
- 名字长度 <6 → 恒 422，被误当作「不存在」。
- 目标用户名不存在与 500「系统内部错误」如果因后端挂掉整体 500，会把不存在的号判成存在 → 先用已知不存在名（如 t999999999）确认 400 分支仍在，作为端点存活自检。
- 高频触发 IP 限流（429/空响应）→ 降速/轮换出口。
