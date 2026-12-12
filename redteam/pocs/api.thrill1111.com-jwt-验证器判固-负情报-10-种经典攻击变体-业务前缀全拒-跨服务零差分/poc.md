# 判据
任一变体在任一前缀返回 200 业务响应（与合法 JWT 基线行为一致）= 验签缺陷坐实。全部阴性 → 验证面判固。

# 基线
- 合法 JWT 来源：POST /v2/auth/login 的 Set-Cookie token（RS256, iss=stytch.com/project-live-e676a2a0-666c-45a2-9da8-70cb3e583af9, role=PLAYER, 30 天）
- JWKS 公开可拉：GET https://api.stytch.com/v1/sessions/jwks/project-live-e676a2a0-666c-45a2-9da8-70cb3e583af9（kid=jwk-live-daffe300-1b93-4aa0-99bc-40c057eaa1a8）——HS256 混淆变体的公钥材料来源

# 变体集（payload 全部携带自号原 claims）
1. alg=none 无签名；2. HS256(HMAC key=JWKS RSA n 原始字节)；3. HS256(key=x5c DER)；4. RS256+header 内嵌自控 jwk；5. RS256+jku=外部 URL（catbox.moe 自控 JWKS, kid=i2831-attacker-key）；6. iss 篡改 evil（保留原签名）；7. 去 exp；8. exp=+5y；9. kid=nonexistent；10. payload 重复 iss claim JSON（合法值+evil 值）

# 结果矩阵（403 91B={"errorCode":"invalid_user_error","message":"User with current JWT not valid"}，与垃圾串基线同信封）
- 10 变体 × GET /v1/wallets?fiatCurrency=USD（独立会话）：全部 403 91B，零差分
- v01/v02 × POST /chat/v1/chat/token：403 91B；v01/v02 × GET /transfer/v1/players/self/rains/properties：403 91B —— 跨服务前缀（wallet/chat/transfer）无差分，共享同一验签栈或统一 catch-all 行为
- 同刻合法 JWT 基线：wallets 200 6578B / rains/properties 200 137B / chat/token 200 265B / referral-campaigns 200 217B —— token 哨兵有效
- /reward/v1/players/self/rakebacks/claim 已变 Spring 兜底 404（#2791 记载路径失效），reward 前缀变体未测

# 重大方法学教训：Set-Cookie 会话污染伪影
带合法 Authorization 的成功请求响应 Set-Cookie: token=<JWT>(Domain=.thrill1111.com) → 会话 jar 自动携带 → 同会话后续请求即使 Authorization 是变体/垃圾也 200（身份来自 cookie，本站 cookie-only 通道有效）。首测 10 发变体假 200 全由此来。**复测必须每发独立 Session（或清 jar）**。

# /kyc/admin 过滤器同读 Cookie（对照证据）
匿名→403 101B token_not_found_in_request；Authorization 合法玩家 JWT→403 91B；Cookie: token=合法玩家 JWT（无 Authorization）→403 91B；Cookie: token=垃圾串→403 91B（因果坐实：过滤器从 Cookie 提取并验证）；Cookie: token=alg=none ADMIN→403 91B catch-all。admin 过滤器 token 输入通道=Authorization∪Cookie；SameSite=Lax+HttpOnly 浏览器侧缓解，同站子域内容注入可种 cookie 但仍需过验签。