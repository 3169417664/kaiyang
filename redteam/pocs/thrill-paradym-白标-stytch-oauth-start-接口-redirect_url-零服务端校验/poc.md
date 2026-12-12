# OAuth 回调劫持探测：两层验证判据（以 Paradym 白标 / Stytch 后端站为型）

## 结论（先看这个）
应用层 redirect_url 零校验 ≠ 可利用。OAuth 回调劫持必须两层都验证：
① 应用侧：attacker 域是否原样进入 OAuth start URL；
② IdP/上游侧：跟进该 start URL，看上游项目级白名单是否兜底。
本靶 ① 成立、② 被拒 → 缺陷真实存在但独立不可利用，判 negative，别再在此路线投入。
防护完全外包给第三方（Stytch）配置，属深度防御缺口：应用自身对 login_redirect_url / signup_redirect_url 无任何校验。

## 前置条件
- 匿名可达的 OAuth start 生成器接口（型：GET /v1/auth/login/google；twitch 同型但部分部署已 404 下线）
- 请求需带 thrill-visitor-id cookie（GET 主站一次即得）+ 浏览器形态 UA（Fastly 挑战仅校验 cookie 存在性）
- 工具：python3 + curl_cffi impersonate=chrome131 trust_env=False 直连

## 探测步骤与判据

### 第①层：应用侧零校验验证
[G2] attacker 直连域：
GET /v1/auth/login/google?login_redirect_url=https%3A//evil-probe.example.com/cb&signup_redirect_url=https%3A//evil-probe.example.com/cb HTTP/1.1
Host: <api-host>
（Cookie: thrill-visitor-id=<浏览器取到的值>）
→ 200 {"redirectUrl":"https://api.stytch.com/v1/public/oauth/google/start?public_token=public-token-live-8e995218-7dd3-4e99-aadd-37ab864b75ba&login_redirect_url=https://evil-probe.example.com/cb&signup_redirect_url=https://evil-probe.example.com/cb&provider_prompt=select_account&provider_focommand execution validation_verify=true"}
判据：attacker 域原样拼进返回的 redirectUrl = 应用侧零白名单校验（成立）

[R1] 后缀形（专测「自家域后缀」类松匹配）：
login_redirect_url=https%3A//<目标主域>.evil-probe.example.com/cb
→ 200 同样原样拼接（应用侧连主域后缀都不比对）

[A1/A2] 缺参默认值泄露（服务端代码默认值即内部回调形态）：
GET /v1/auth/login/google（无参）
→ 200 ...&login_redirect_url=http://api.thrill.com:80/v1/auth/jwt&signup_redirect_url=...
收获：明文 http + 内部主域 + 平台 JWT 换发口路径（换发口契约见关联条目）

### 第②层：上游 IdP 白名单兜底验证（逐形态跟进返回的 start URL）
[S1] evil 直连域跟进 → 400 {"error_type":"no_match_for_provided_oauth_url","error_message":"The oauth redirect url in the request did not match any redirect URLs set for this project."}
[S2] query 拼接形（合法回调 + attacker query：login_redirect_url=https%3A%2F%2F<目标主域>%2Fauth%2Fcallback 等变体）→ 400 {"error_type":"query_params_do_not_match"}
[S3] http 默认值跟进 → 400 {"error_type":"invalid_login_oauth_url","error_message":"login_redirect_url format is invalid. Common issues include using http instead of https"}
判据：三种形态全被上游项目级白名单精确匹配拒绝 = 利用链断在 IdP 配置，本缺陷独立不可利用。

## 失败/不可利用的常见原因
- IdP（Stytch / Supabase / Auth0 等）项目级 redirect 白名单是精确匹配：后缀形、query 拼接形、http 降级形各有独立错误码，只用单一 evil 域测一次就下结论会漏判——三种形态都要过一遍。
- 合法回调终点本身即平台 JWT 换发口 /v1/auth/jwt（Stytch authenticate → Set-Cookie 自家 JWT），该口注入面已另条证否（见关联）。
- public_token（public-token-live-...）设计上嵌在前端、公开可见，不是凭据，别误报泄露。

## 证伪条件（何时本 negative 结论作废）
- Stytch 项目白名单未来加入宽匹配条目（如通配子域）→ 升级为可利用 OAuth 回调劫持；
- 目标更换为无白名单的 provider → 同上。
- 复检方法：只需重跑 [S1][S2][S3]，400 错误码消失即翻转。

## 关联
- 换发口 /v1/auth/jwt 完整契约与同型判定法：知识库 id=5785「Paradym 白标（Stytch 后端）平台 JWT 换发口 /v1/auth/jwt 实测契约」（recon/template, positive）。
- 附带证实：OAuth 回调合法终点 = 平台 JWT 换发口 /v1/auth/jwt。