# kol.btcc.com 结算门户 CORS 任意 Origin 反射 + Allow-Credentials:true

## 定性
KOL/合伙人结算门户 `https://kol.btcc.com` 的 `/api` 前缀对**任意 Origin**（含 `https://evil.example` 与 `null`）原样回显
`Access-Control-Allow-Origin`，并始终返回 `Access-Control-Allow-Credentials: true`；预检还放开
`token / authorization / gmt` 自定义鉴权头与 `HEAD,GET,POST,PUT,DELETE,PATCH` 全方法。
响应带 `Vary: Origin`，说明是应用层 Spring CORS 过滤器按请求 Origin 动态回显，不是 Cloudflare/CDN 的静态头。

## 复现（一条命令验证一项）
```bash
T=https://kol.btcc.com
CURL="curl -k --http1.1 --noproxy '*' -D -"

# 1) 预检：任意 Origin + 自定义鉴权头
$CURL -X OPTIONS \
  -H 'Origin: https://evil.example' \
  -H 'Access-Control-Request-Method: POST' \
  -H 'Access-Control-Request-Headers: content-type,token,authorization,gmt' \
  $T/api/v2/settlement/agent-commission/admin/queries
# 命中：
# HTTP/1.1 200 OK
# Access-Control-Allow-Origin: https://evil.example
# Access-Control-Allow-Credentials: true
# Access-Control-Allow-Headers: content-type, token, authorization, gmt
# Access-Control-Allow-Methods: HEAD,GET,POST,PUT,DELETE,PATCH
# Vary: Origin / Access-Control-Request-Method / Access-Control-Request-Headers

# 2) 实际请求：鉴权拦截的接口也会先回 CORS 头
$CURL -H 'Origin: https://evil.example' $T/api/users/agent-info/
# 命中：
# HTTP/1.1 200 OK
# Access-Control-Allow-Origin: https://evil.example
# Access-Control-Allow-Credentials: true
# {"code":10401,"message":"Not logged in, please log in first",...}

# 3) null Origin（sandboxed iframe / data: 页面）同样放行，排除固定白名单
$CURL -H 'Origin: null' $T/api/users/status/queries/export
# 命中：
# Access-Control-Allow-Origin: null
# Access-Control-Allow-Credentials: true

# 4) 阴性对照：不带 Origin / 同配置在其他正常 200 接口上同样生效
$CURL $T/api/checkToken          # 无 ACAO
$CURL -H 'Origin: https://another-random.example' $T/api/checkToken   # 回显该随机 Origin
```

## 判据
三项全中才算成立：
1. 预检对非白名单 Origin 返回同一 Origin 且 `ACAC: true`，并允许 `token/authorization` 头；
2. 实际 API 响应同样逐字回显并 `ACAC: true`；
3. `Origin: null` 也被放行（证明不是固定白名单/字符串匹配）。

证伪条件：非白名单 Origin 不再被回显（返回固定值或 `ACAO: *` 且无 ACAC），或预检拒绝 token/authorization 头。

## 影响边界（如实，别夸大）
- 网关实测用自定义头 `Token` / `Authorization` 鉴权；请求携带 `Cookie: token=deadbeef` 仍返回 10401，
  且跨源 JS 无法直接读取或自行设置他人 token → 「任意站点直接盗数据」不成立。
- 该配置要变成真实数据泄露，需满足其一：
  - a) 网关同时接受域级 Cookie 会话（`Cookie: token=<victim>` 有效时，`ACAO` 回显 + `ACAC:true` 即可跨源读取结算/用户 API）；
  - b) 存在 token 泄露面：前端 token cookie 非 HttpOnly、作用域 `domain=.btcc.com`，任一 btcc.com 子域有输出编码/XSS 即可读出 token，再由恶意页跨源携带。
- 因此本条按 medium 记录：**配置缺陷 100% 可复现，端到端数据外带依赖上述前置之一**。

## 失败排查
- 加了系统/记录代理但没 `--noproxy '*'` → CORS 头被代理改写或剥离（最常见假阴性）。
- 只测 GET 不测 OPTIONS：部分网关仅预检短路放行，GET 回固定白名单。
- `--http2` 遇网关 EOF（经代理时偶发），改 `--http1.1` 或重试。
- 把 `ACAO: *` + `ACAC: true` 当成同一种「逐字回显」缺陷：浏览器规范下二者互斥，通配不能带凭据。