# 站群 SSO token 同步接口匿名可写（JSONP + Cookie 注入）

## 前置条件
- 只需 HTTPS 出网，无账号/Cookie/Token。
- DNS 被 fake-ip/代理劫持时加 `--noproxy '*'`（或临时 unset http_proxy/https_proxy）。
- 先从前端 bundle 找站群清单：通常有一个 `site_sso.js` / `siteArray` 之类数组，列出全部子域（如 www、m、mapi 等），逐个验证。

## 请求与判据（按顺序）

### 1) 站点侧同步接口（主要入口）
```
curl -sk --noproxy '*' -i 'https://www.<站点>.<tld>/setsso?token=probeXYZ&callback=cb'
```
成立判据（三项同时满足）：
- 状态 200，Content-Type text/html；
- 响应体形如 `cb({"status": "sucess"})`（JSONP 回调名可控、拼写就是 `sucess`）；
- 响应头 `Set-Cookie: PHPSESSID=XXXXXXXXXXXXXXXXXXXXXXXXXX

### 2) 上游主站同款接口
```
curl -sk --noproxy '*' 'https://www.<主站>/open-api/v1/auth/sync?token=probe&callback=cb'
```
成立判据：200 + `{"code":"200","msg":"good"}`（同样不校验 token 真实性）。

### 3) 限制点复核（必做，决定严重度）
把注入的 Cookie 带去打一个需登录的业务接口：
```
curl -sk --noproxy '*' -X POST 'https://www.<站点>.<tld>/api/order-info' \
 -H 'Content-Type: application/json' -b 'sso_token=probeXYZ' -d '{}'
```
实测返回 `{"code":306,"msg":"用户未登录"}` → 注入 token 未被服务端当作有效会话，**不能换算登录态**。
结论口径：接口匿名可写（会话固定/跨站身份注入暴露面，medium），但对资金/取码链路无产出。

## 影响与后续可延伸的方向
- 严格来说这是「可被任意页面写入 sso_token」的会话固定原语：若某处用 `sso_token` 做「一次校验 + 本地信任」，或存在把 sso_token 换用户身份的 convert 接口（如 /api/sso/convert、/user/ssoLogin），则可能升级为登录态注入。拿到目标后优先找：sso_token→会话/sso_token→用户 ID 的兑换链、以及 Cookie 是否被后端 Cookie/Session 解析器信任。
- 该 Cookie 非 HttpOnly → 也便于 XSS 窃取/写入，双重放大。

## 失败/不成立时常见原因
- 响应体不是 JSONP 而是 404/错误页：路径前缀不同（有的在 /api/setsso、/sso/setsso）。
- 有 Set-Cookie 但带了 HttpOnly 且业务层强校验 → 仍可写但利用价值低，按暴露面记 medium。
- 业务接口返回 306/未登录 → 正常，属服务端会话另验，别写成打通。
