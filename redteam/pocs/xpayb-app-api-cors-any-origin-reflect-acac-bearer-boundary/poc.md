# XPpay 后端 CORS 任意 Origin 反射 + Allow-Credentials:true（app.xpayb.com / xpayw.com / *.xpapp111.pro）

## 结论
- `Access-Control-Allow-Origin` 对任意请求 Origin 逐字回显（含 `Origin: null`），同时 `Access-Control-Allow-Credentials: true`。
- OPTIONS 预检不经鉴权即短路放行，`allow-methods: GET,POST,PUT,PATCH,DELETE,OPTIONS`，`allow-headers: authorization, content-type`。
- 该行为在 **app.xpayb.com、xpayw.com、*.xpapp111.pro 三个域**上一致出现 → 属应用层（Spring）全局 CORS 配置，不是单域偶发；同域静态层不反射（见对照组），排除 CDN/边缘层伪阳性。
- 认证面为 `sessionStorage` 中的 Bearer token（前端 app.js 约 163145B，`Authorization: Bearer ...`；`document.cookie` / `withCredentials` 命中 0；无 Set-Cookie），
  浏览器不会自动携带凭据 → 端到端跨源读取不成立。
- 被反射端点实测均为匿名公开配置（`/api/v1/app/config`、未登录即可打的 `/mch-api/v1/auth/captcha`），finding#916 因此按 **low** 定性；finding#572 按「配置层信任边界失效」按 **medium** 定性。两者不矛盾：缺陷真实且在三个域上普遍存在，但当前无凭据自动携带、无可读敏感数据。
- 一旦该站改为 Cookie 会话，或同款 CORS 过滤器被复用到带 Cookie 的网关，本缺陷立刻升级为跨域读取账户/资金数据（high/critical）。

## 原始请求与响应

### ① 简单请求反射（app.xpayb.com，2026-11-19 05:06–05:08 UTC）
```
GET /api/v1/app/config HTTP/2
Host: app.xpayb.com
Origin: https://evil.example
```
```
HTTP/2 200
vary: Origin
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
```

### ② Origin: null 复核（排除白名单固定值；finding#916 复验同样成立）
```
GET /api/v1/app/config HTTP/2
Host: app.xpayb.com
Origin: null
```
```
HTTP/2 200
access-control-allow-origin: null
access-control-allow-credentials: true
```
说明：`null` 为 sandboxed iframe / `data:` / `file:` 页面的源，也被无条件回显 → 防护策略是「无条件回显」而非白名单。

### ③ 预检放行任意方法与自定义头
```
OPTIONS /api/v1/user/info HTTP/2
Host: app.xpayb.com
Origin: https://evil.example
Access-Control-Request-Method: DELETE
Access-Control-Request-Headers: authorization,content-type
```
```
HTTP/2 200
access-control-allow-origin: https://evil.example
access-control-allow-methods: GET,POST,PUT,PATCH,DELETE,OPTIONS
access-control-allow-headers: authorization, content-type
access-control-allow-credentials: true
```

### ④ 镜像域复现（finding#916，2026-11-19T21:40Z 前后，curl 8.18.0 --noproxy 直连、串行 ≥2s、只读）
```
GET /mch-api/v1/auth/captcha HTTP/1.1
Host: xpayw.com
Origin: https://evil23613.example
```
```
HTTP/2 403
access-control-allow-origin: https://evil23613.example
access-control-allow-credentials: true
```
```
GET /api/v1/app/config HTTP/1.1
Host: k7m2p9.xpapp111.pro
Origin: https://evil23613.example
```
```
HTTP/2 200
access-control-allow-origin: https://evil23613.example
access-control-allow-credentials: true
```
判读：403 不影响结论 —— CORS 头在业务拒绝之前下发；换域仍逐字反射 = 应用层全局配置。

### ⑤ 阴性对照：同域静态层不反射
```
GET / HTTP/2
Host: xpayw.com
Origin: https://evil23613.example
```
```
access-control-allow-origin: https://sjkdfhsdfhkds.com   # 固定值，不随 Origin 变化
```
结论：反射头来自后端应用，不是前置 CDN/WAF 统一注入。

### ⑥ 可利用性边界（关键对照）
```
GET /api/v1/wallet HTTP/2
Host: app.xpayb.com
Origin: https://evil.example
```
```
HTTP/2 401
access-control-allow-origin: https://evil.example
{"message":"登录已过期，请重新登录","ok":false}
```
说明：CORS 头在鉴权之前下发，服务端 CORS 语义缺陷成立；但数据仍受 Bearer 鉴权保护。

## 判据
1. ACAO 与请求 Origin 完全一致（换两个不同 Origin 都跟着变，含 `null`）；固定值/`*` 都不算。
2. 同时存在 `Access-Control-Allow-Credentials: true`（缺此条则浏览器跨源读取不成立，只算信息性）。
3. OPTIONS 预检返回 200/204 且 allow-headers 含 `authorization`（决定能否跨源带自定义鉴权头）。
4. 多域/多路径复现 + 同域静态层阴性对照 → 确认是应用层全局配置，排除 CDN 伪阳性。
5. 定级前必须确认凭据载体：Cookie 会话 → high/critical；sessionStorage+Bearer 且端点为公开数据 → low/medium（配置缺陷）。
6. 证伪条件：任意 Origin 反射但缺 ACAC:true；或后端使用 Cookie 会话且被反射端点返回用户私有数据 → 影响应升级。

## 复现脚本（bash）
```bash
#!/usr/bin/env bash
# 用法: bash xpayb_cors_probe.sh https://app.xpayb.com
H="${1:-https://app.xpayb.com}"
# 必须直连：走代理会剥离/改写 CORS 头
C='curl -sS --noproxy * -k'

echo '== [1] 主判据：任意 Origin 反射 + ACAC =='
curl -sS --noproxy '*' -k -D - -o /dev/null -H 'Origin: https://evil.example' \
  "$H/api/v1/app/config" | grep -i '^access-control\|^vary'

echo '== [2] Origin: null 复核 =='
curl -sS --noproxy '*' -k -D - -o /dev/null -H 'Origin: null' \
  "$H/api/v1/app/config" | grep -i '^access-control'

echo '== [3] 预检：DELETE + authorization 头 =='
curl -sS --noproxy '*' -k -X OPTIONS -D - -o /dev/null \
  -H 'Origin: https://evil.example' \
  -H 'Access-Control-Request-Method: DELETE' \
  -H 'Access-Control-Request-Headers: authorization,content-type' \
  "$H/api/v1/user/info" | grep -i '^access-control'

echo '== [4] 跨镜像域 =='
for M in https://xpayw.com/mch-api/v1/auth/captcha https://k7m2p9.xpapp111.pro/api/v1/app/config; do
  echo "-- $M"
  curl -sS --noproxy '*' -k -D - -o /dev/null -H 'Origin: https://evil.example' "$M" \
    | grep -i '^HTTP\|^access-control'
  sleep 2
done

echo '== [5] 阴性对照：静态层不反射 =='
curl -sS --noproxy '*' -k -D - -o /dev/null -H 'Origin: https://evil.example' https://xpayw.com/ \
  | grep -i '^access-control'

echo '== [6] 边界对照：无 token 受保护接口 =='
curl -sS --noproxy '*' -k -D - -H 'Origin: https://evil.example' "$H/api/v1/wallet" | tail -20
```

## 前端凭据载体确认
```bash
curl -sS --noproxy '*' -k -o app.js "$H/app.js"   # 实际路径以 index.html 中 <script src> 为准
ls -l app.js
grep -o 'sessionStorage\|localStorage\|document\.cookie\|withCredentials\|Authorization' app.js | sort | uniq -c
curl -sS --noproxy '*' -k -D - -o /dev/null -X POST "$H/api/v1/auth/login" -H 'Content-Type: application/json' -d '{}' | grep -i set-cookie
# 期望：命中 sessionStorage / Authorization: Bearer；set-cookie 为空
```

## 常见误判
- **假阴性**：执行机有系统代理，Origin 被改写或 CORS 头被剥离 → 一律加 `--noproxy '*'`（Windows 用 `curl.exe`）。
- **假阳性**：代理返回 200 页面并自带 CORS 头；对照响应体是否为真实业务 JSON，并做同域静态层阴性对照。
- **假阳性（CDN）**：边缘层统一注入 CORS 头；判据是同域静态资源/根路径不反射或恒定固定值。
- **过度定级**：只看到反射就写「跨域获取资金」。必须先验证凭据是否随请求自动携带（Cookie vs Bearer/sessionStorage），以及端点是否返回私有数据。
- **403 误判为不成立**：CORS 头在业务层拒绝之前下发，403 响应带 ACAO+ACAC 依然是有效阳性。
- **前置层干扰**：本目标 nginx/1.24.0 反代；若换成 CDN 缓存层，注意 `vary: Origin` 缺失可能带来缓存投毒风险（本目标有 vary: Origin）。