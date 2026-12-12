## 端点
- 取 state: POST https://fapi.coinglass.com/coin-community/api/user/oauth/nonce  body: provider=google|apple
  → google: clientId=640196297908-aflop89vr1qif04nmr5u1qkd2kf9i82a.apps.googleusercontent.com；apple: clientId=com.coinglass.web；均返回 state/nonce，无 Set-Cookie
- 换票: POST /coin-community/api/user/v2/google/auth  (code,state,params,from)
- 换票: POST /coin-community/api/user/apple/auth  (token,state,params,from) —— Apple 用 identity token，不是 code

## 已实测成立
- 异 UA / 异 Cookie / Origin: evil.example 或 null / 换出口 IP / 改 params,from / 同 state 重复提交 → 全部通过 state 校验，仅换票失败（40001 Google authorization failed），说明 state 未绑定调用方且失败不消费。
- 垃圾/截断 state → "Please restart authorization"；缺 state → "Required String parameter 'state' is not present"（真假分叉）。
- 换票响应头：access-control-allow-origin: * 且 access-control-allow-credentials: true（组合非法，浏览器拒绝读取）。

## 已实测失败（不要重复）
- google/auth 额外传 id_token / credential / token：被忽略，仍走 code 换票。
- apple/auth 传 alg=none 自签 JWT（iss=appleid.apple.com, aud=com.coinglass.web, email_verified=true）→ "Invalid OAuth token"，真实签名校验。
- 无真实 code 时失败路径零 Set-Cookie，拿不到 at/rt。

## 完成利用的条件（本环境不具备）
攻击者自有 Google 账号 → 打开 authorize URL（client_id 同上, redirect_uri=https://www.coinglass.com/google_auth/callback, response_type=code, scope=openid email profile, state=<匿名取的新 state>, nonce）→ 授权后截获 code → 在受害者浏览器跨站 form POST code+state 到换票接口 → 受害者被写入攻击者账号 at/rt（Domain=coinglass.com，无 HttpOnly/Secure/SameSite，Lax 默认仍允许顶层 GET 携带）。Apple 侧同理需 Apple 签发的 identity token。