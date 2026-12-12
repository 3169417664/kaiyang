# TOTVS Identity social-login provider 解析链：匿名 authorize URL + 回调消费调用方 id_token

## 1) 匿名取 authorize URL（零凭据）
GET /api/social-login/v1/providers/{providerId}/url?companyDomain=<域>
→ 200
{"url":"https://<IDP>/auth/realms/<realm>/protocol/openid-connect/auth?redirect_uri=https://<HOST>/api/social-login/v1/companies/<companyId>/providers/<providerId>/login&client_id=<cid>&response_type=code&scope=openid …","_expandables":[]}

- URL 无 state / nonce / code_challenge（provider 配置常为 nonce=false, pkce=false）
  → 任意匿名方均可反复取值并直接重放，授权码流程缺失 CSRF/重放绑定。
- 泄露内部 companyId（本靶标 9e6de7e7155d442aa5d1d851669be7e1，同时也是 CloudPass
  SAML receiveSSORequest/{tenantUUID}/ 的 SP 租户 UUID）。
- 响应头带 X-Idm-Task-Id（请求追踪，可用于核对同一请求）。
- 换 companyDomain=<同租户的另一个域名> 回逐字节相同 body（sha a0d8f1add23b779a）
  → 服务端 tenant 解析不严格绑定传入域名，companyId 由 provider 侧反查得出。

## 2) “已登录”兄弟路由不校验会话/属主
GET /api/social-login/v1/companies/{companyId}/providers/{providerId}/url
不带任何 Cookie → 200，body 与第 1 步同 sha ⇒ 无会话也能走该分支，也不校验 companyId 属主。

## 3) 回调 /login 消费调用方 id_token（会话铸造入口）
GET /api/social-login/v1/companies/{companyId}/providers/{providerId}/login
- 无参 → 400 IDM_SOCIAL_LOGIN_0036
  「Params: {access_token=null, id_token=null, shallRedirect=true}」
- ?id_token=aaaa&access_token=aaaa → 400，外层 code=IDM_SOCIAL_LOGIN_0021
  detailedMessage="Index 1 out of bounds for length 1"
  causedBy=java.lang.ArrayIndexOutOfBoundsException
  ⇒ 在无会话、无 state 前提下把调用方提交的 id_token 按 "." 切分解析，
    是 id_token 伪造 / 签名校验判活的入口（不是登录后才走的分支）。

## 4) 阴性对照（判活必备）
- 随机 providerId + 合法 companyDomain → 404 130B {"code":"IDM_BASE_0002"}（存在性 oracle）
- 随机 companyId → 边缘 403 / 919B CloudFront 拦截页
- /url 不带 companyDomain → 400 IDM_SYNC_ERROR_0001
- 任意不存在路径 → 404 / 0B

## 5) 定性
前端 bundle createLoginURLForProviderWithForwardParam 显示 /url 是“登录前”设计内调用，
所以不是未授权访问本身；风险点是【无 state/nonce/PKCE 的可重放 authorize URL】+
【内部租户 companyId 泄露】+【回调直接解析调用方 token】三者串成的链。
归类取 auth-bypass（会话铸造入口可被调用方参数驱动），信息泄露面单列 info-leak 条目。

## 复用步骤
- 先 GET /api/social-login/v1/providers?companyDomain=<tenant> 拿 providerId；
- 再按 1–3 取形态，按 4 做阴性对照；
- 边界：只读 GET、不跟随跳到 IdP、不登录、不伪造有效 token。