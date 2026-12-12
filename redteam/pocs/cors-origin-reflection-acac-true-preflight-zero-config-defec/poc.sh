# CORS 反射任意 Origin + Access-Control-Allow-Credentials: true（跨域可读配置缺陷）

## 0. 判据（两发定生死，零凭据）
```bash
H='https://<HOST>'
# ① 预检：任意 Origin 是否被原样反射，且是否同时下发 allow-credentials: true
curl -sk --noproxy '*' -D - -o /dev/null \
  -H 'Origin: https://evil-probe.example' \
  -H 'Access-Control-Request-Method: GET' \
  -H 'Access-Control-Request-Headers: authorization,content-type' \
  -X OPTIONS "$H/api/v1/<任意需鉴权路径>"
# 命中：204
#   access-control-allow-origin: https://evil-probe.example      ← 逐字等于请求 Origin（不是 *）
#   access-control-allow-credentials: true
#   access-control-allow-headers: *
#   access-control-allow-methods: GET, POST, PUT, DELETE, OPTIONS
#   access-control-max-age: 86400

# ② 实际业务响应同样反射（带自有合法 JWT）
curl -sk --noproxy '*' -D - -o body.json \
  -H 'Origin: https://evil-probe.example' \
  -H "Authorization: Bearer <自有 JWT>" "$H/api/v1/merchant/profile"
# 命中：200 + access-control-allow-origin: https://evil-probe.example + access-control-allow-credentials: true
```

## 1. 为什么这算缺陷（浏览器语义）
- 只有 `ACAO: <具体 Origin>` + `ACAC: true` 的组合才允许浏览器**携带凭据**跨域读取响应体；
  `ACAO: *` 与 `ACAC: true` 并存是非法组合（浏览器直接拒）。
- 服务端不查白名单、把请求 Origin 原样反射 ⇒ 任意站点脚本都在白名单内。
- `allow-headers: *` 更进一步：任意自定义头（含 Authorization）都可通过预检。
- **区分于固定白名单**：换 3~4 个不同 Origin（含 `null`、`http://127.0.0.1`）各发一发，
  若响应头逐字跟着变 ⇒ 反射；若恒为同一个域 ⇒ 白名单，本条不成立。

## 2. 危害上限（必须如实评估，别直接报 high）
先确认"凭据载体"是什么：
- 若业务鉴权 = `Authorization: Bearer <JWT>` 且 token 存 **localStorage** ⇒
  浏览器**不会**为跨域 XHR 自动附带该头，光靠 CORS 读不到他人数据，只能定 low。
- 若存在随请求自动发送的 **Cookie**（尤其 Path=/ 且无 SameSite 的），
  则跨域脚本可携带该 Cookie 读/写接口 ⇒ 立刻升级为跨域会话劫持面。
- 本例实测：Bearer JWT 存 localStorage（前端 `getAuthHeader()`），故只能定 low；
  但页面同时下发了 `security_verified` / `verify_method` / `verified` 三个
  `Max-Age=86400, Path=/` 且无 SameSite 的 Cookie ⇒ 对"反自动化闸门"构成跨域操作面。
  一旦后续引入 Cookie 承载的会话，该配置立即升级。

## 3. 失败常见原因
1. 走了平台 mitm 代理 → Origin 头被剥离/改写 → 永远看不到反射（假阴性）。必须 `--noproxy '*'`。
2. 打到 CDN 静态缓存 → 响应头来自缓存，不带 CORS 逻辑。加随机 query（`?cb=<ts>`）再试。
3. 只测 OPTIONS：部分实现只在预检加头、实际响应不加（或反之）。两发都要做。
4. 用 `ACAO: *` 就下结论：`*` + `ACAC:true` 浏览器不接受，价值远低于逐字反射。
5. 路径选错（打到不存在的路由）：先确认目标路径返回 200/正常信封，再看头。

## 4. 组合价值
- 与"点击型人机验证墙零会话绕过"叠加时：CORS 让攻击者站点可直接用受害浏览器已有的
  `verified` Cookie 打验证墙相关接口，形成跨域操作面。
- 与子域接管叠加时：若允许的子域可被接管，反射型 CORS 的"任意 Origin"要求反而不再必要。