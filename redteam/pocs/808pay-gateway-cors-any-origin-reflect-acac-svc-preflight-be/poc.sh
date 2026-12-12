# 808Pay/988Pay 系 /svc 网关：任意 Origin（含 null）逐字反射 + Allow-Credentials:true + 预检放行

## 1. 适用面
808Pay / 988Pay 同系 SPA：Vue3 登录页（`/login?id=<id>&redirect=/scanToThird`）+ `/svc/<base64url(GCM(path))>` 加密网关 + `GET /key/v3/get` 下发服务器 P-256 公钥。
认证是 `Authorization: Bearer <token>`，token 存 localStorage（键常为 `ACCESS-TOKEN` / `DB_ACCESS_TOKEN`），**全站不下发 Cookie 会话**。
CORS 过滤器位于边缘/网关，在业务鉴权之前执行，所以 200/401/400 响应同样带 `Access-Control-*`。

## 2. 前置条件
- 零凭据、只读 GET/OPTIONS，串行间隔 ≥1s。
- **必须 `curl --noproxy '*'`**：执行机挂系统/记录代理时，Origin 与 CORS 响应头可能被改写或剥离 → 假阴性（本类最常见误判）。
- 目标前置 EdgeOne 时，代理隧道访问 443 常在 TLS 握手阶段被掐断（curl 35/EOF），改用 `--resolve <host>:443:<源站IP>` 钉住源站。
- 打 /svc 需复刻加密客户端（见 kb#39499 / 本族「/svc 加密客户端」条目）。

## 3. 复现（五发定生死）

```bash
H=ps.dckjwang.cn; IP=43.159.98.76        # 换目标只改这两行
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36'
C="curl -sS --noproxy '*' --resolve $H:443:$IP -A '$UA'"

# ① 主判据：任意 Origin 逐字反射 + ACAC:true（用匿名 200 接口最稳，零凭据）
eval $C -D - -o /dev/null -H "'Origin: https://evil.example'" "https://$H/key/v3/get"
#   期望：HTTP/2 200
#         access-control-allow-origin: https://evil.example
#         access-control-allow-credentials: true
#         access-control-expose-headers: Content-Type, Authorization, x-sign

# ② 排除“白名单恰好含该域”：换第二个域 + Origin: null
eval $C -D - -o /dev/null -H "'Origin: https://zz-probe-2.example'" "https://$H/key/v3/get" | grep -i '^access-control'
eval $C -D - -o /dev/null -H "'Origin: null'" "https://$H/key/v3/get" | grep -i '^access-control'
#   null 也逐字回显 ⇒ 无任何白名单/前缀校验

# ③ 真实业务通道 /svc 的预检被放行
eval $C -D - -o /dev/null -X OPTIONS \
  -H "'Origin: https://evil.example'" \
  -H "'Access-Control-Request-Method: POST'" \
  -H "'Access-Control-Request-Headers: x-key,x-sign'" "https://$H/svc/abcd"
#   期望：200 + ACAO 反射 + ACAC:true + access-control-allow-headers: * + access-control-max-age: 3600
#   对照：OPTIONS / 或 /api/... 通常 405 —— 别拿 405 当整站阴性

# ④ 鉴权失败响应也带 CORS 头（证明在鉴权之前下发）
#   用加密客户端打一个需登录的接口（如 /api/v1/mms/front/account/info）
#   -> 401 {"code":10004,"msg":"您未登录或登录已失效"}，同时仍有 ACAO 反射 + ACAC:true

# ⑤ 决定性边界：判认证载体（决定定级与写法）
eval $C -D - -o /dev/null -X POST -H "'Content-Type: application/json'" \
  -H "'Origin: https://evil.example'" \
  --data '{"username":"13800000000","password":"<REDACTED>"}' "https://$H/svc/<b64(/api/v1/auth/mms/login)>" | grep -i set-cookie
#   无 Set-Cookie；前端 token 存 localStorage，请求以 Authorization: Bearer 携带
#   顺带核对 /api/v1/upms/*、/api/v1/auth/captcha/v2/get、/api/login 的 set-cookie 也均为空

# ⑥ 阴性对照：去掉 Origin 头，响应不应出现任何 access-control-*
eval $C -D - -o /dev/null "https://$H/key/v3/get" | grep -i '^access-control' || echo "[ok] 无 Origin 不回 CORS 头 = 按请求反射"
```

## 4. 判据
①～④ 全中 ⇒ 「任意 Origin 反射 + 允许携带凭据 + 预检放行」的 CORS 配置缺陷成立。
⑥ 用于确认头是按请求 Origin 反射，而不是固定 `*` 或固定域名。

## 5. 边界与定级（报告必须写，否则会被打回）
- `ACAC:true` 只有在浏览器会**自动附带凭据**时才可被滥用。本站凭据是 `Authorization: Bearer`（localStorage），第三方页面无法让浏览器自动带上受害者 token；
  因此 **「跨源读取已登录数据 / 会话劫持」不成立，不要这样写**。
- 实际影响：对**匿名即可读**的接口做跨源读取（这些接口本来也不需要凭据）+ CORS 配置缺陷本身。定级 low。
- 反过来：同一套五发打到采用 Cookie 会话（非 HttpOnly token cookie、SameSite=None/Lax 可绕）的站点，第 ⑤ 步会显示 Set-Cookie ⇒ 立即升为 high/medium 并按跨源读取敏感数据取证。
- 注意 `expose-headers` 里出现 `Authorization`、`x-sign` 只是允许 JS 读这些响应头，不等于泄露 token。

## 6. 常见失败原因
- 看不到 ACAO：走了代理；或 `--resolve` 落到另一台边缘节点（body/头不同，钉 IP 复测）。
- OPTIONS 405：只有 `/svc` 这类真实网关前缀实现了预检，`/`、`/api/...` 常常不实现。
- 401/400 上无 CORS 头：个别实现只在 2xx 上加 CORS，此时以第 ① 步的 200 接口为准。
- 第 ⑤ 步出现 Set-Cookie：说明该站是 Cookie 会话，本条的低危结论不适用，按高危路线继续取证。