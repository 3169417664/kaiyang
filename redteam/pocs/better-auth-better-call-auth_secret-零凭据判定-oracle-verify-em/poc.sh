# better-auth AUTH_SECRET 判定 oracle（实测于 static.gptvip.pro，better-auth ~1.3.x / better-call bundle）

## 为什么用它
better-auth 部署里唯一「零凭据 + 零状态变更 + 能判 secret 真伪」的入口是 /api/auth/verify-email，
因为它对用户提供的 JWT 直接做 HS256 验签，且失败分支可区分「签名错」与「过期」。

## 源码依据（chunk 级原文）
```js
rz("/verify-email",{method:"GET",query:W.object({token:W.string(),callbackURL:W.string().optional()}),...
 async e=>{
   let t;
   function r(t){ if(e.query.callbackURL){ if(e.query.callbackURL.includes("?")) throw e.redirect(`${e.query.callbackURL}&error=${t}`);
     throw e.redirect(`${e.query.callbackURL}?error=${t}`)} throw new X("UNAUTHORIZED",{message:t}) }
   let{token:o}=e.query;
   try{ t=await nD(o,new TextEncoder().encode(e.context.secret),{algorithms:["HS256"]}) }
   catch(e){ if(e instanceof oC) return r("token_expired"); return r("invalid_token") }
   let n=W.object({email:W.string().email(),updateTo:W.string().optional()}).parse(t.payload),
       i=await e.context.internalAdapter.findUserByEmail(n.email);
   if(!i) return r("user_not_found");
   ...
 })
```
- `nD` = jose `jwtVerify` 封装（内部 `nP` → `nO`：先解 Compact JWS，再验签，再校验 claims）。
- `oC` = jose 的 JWTExpired 类，`static code="ERR_JWT_EXPIRED"`。
- 因此分支读法：**invalid_token = 签名没过**；token_expired = 签名过了但过期；user_not_found = 签名过了。

## 判定矩阵
| 观察 | 结论 |
|---|---|
| `?error=invalid_token`（未过期 token） | 候选 secret ≠ 真实 secret |
| `?error=token_expired`（过期 token） | 候选 secret = 真实 secret（签名通过） |
| `?error=user_not_found` | 候选 secret = 真实 secret（签名通过，邮箱不存在） |
| `200 {"status":true,...}` | 签名通过且该邮箱真实存在——**会改状态，禁止用真实账号试** |

关键技巧：**用同时打「未过期」与「已过期」两条**。只打未过期时 invalid_token 有两种解释（签名错 / claims 错），
加上过期对照就能锁死——若真密钥，过期那条必是 token_expired。这一步是把「阴性」变成「可判死」的关键。

## 配套：离线 HMAC 复核（零发包）
better-auth 的会话 cookie 与 verify-email JWT 共用同一个 `e.context.secret`：
```js
await e.setSignedCookie(e.context.authCookies.sessionToken.name, t.session.token, e.context.secret, ...)
```
`getSignedCookie` 的约束：`lastIndexOf(".")` 拆分，`sig.length===44 && sig.endsWith("=")`，
`HMAC-SHA256(key=secret, msg=token)` → `base64`（标准字母表，带 padding）。
所以拿到任意一条服务端下发的 `__Secure-better-auth.session_token`，就能离线枚举候选 secret。
注意 cookie 值经过 URL 编码（`%2B` `%2F` `%3D`），必须先 unquote 再拆，否则 sig 长度会算成 43 而误判结构不符。

## 反面教材：不要用 reset-password 做 oracle
```js
rz("/reset-password/:token",{method:"GET",query:W.object({callbackURL:W.string()}),...
 async e=>{ let{token:n}=e.params,{callbackURL:i}=e.query;
   if(!n||!i) throw e.redirect(n1(e.context,i,{error:"INVALID_TOKEN"}));
   let s=await e.context.internalAdapter.findVerificationValue(`reset-password:${n}`);
   if(!s||s.expiresAt<new Date) throw e.redirect(n1(e.context,i,{error:"INVALID_TOKEN"}));
   throw e.redirect(...) })
```
它**不验签**，token 是 DB verification 表的 identifier。签发侧 `let i=nN(24)`（`nN = nk("a-z","A-Z","0-9")(len)`）
即 24 字符随机 ≈143bit，离线构造不出来。所以「自签 reset-password JWT 重置口令」这类思路在 better-auth 上不成立，
无论 secret 强弱。同理 cookieCache 未启用时（Set-Cookie 里无 `better-auth.session_data`），会话 cookie 也是
有状态 token（DB 主键），光有 secret 也伪造不了别人的会话。

## 副作用与边界
- 一律用**不存在的邮箱**（如 `nonexistent-probe@invalid.example`），永不触发 `updateUserByEmail({emailVerified:true})`。
- 每条之间 ≥2.5s，串行。
- 必须 `--noproxy '*'`：平台 mitm 代理对这类 Vercel 目标 TLS 不通，走代理会得到连接失败而非真实响应。
- 命中 `token_expired`/`user_not_found` 后仍**不要**去提交新口令或验证真实账号，改从 DB / 后台逻辑面收口。