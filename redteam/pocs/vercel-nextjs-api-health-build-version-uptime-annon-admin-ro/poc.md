# Vercel 部署站：零鉴权构建指纹泄露 + 后台路由族枚举（诚实版：只到壳层）

## 结论
零凭据可读 `GET /api/health` 返回的**构建版本号**与**进程运行时长**（真实进程指标，两次请求 uptimeSeconds 递增，非静态桩）；
并可通过 `/admin` 307 与 6 个 admin 子路由的 307（location 均带 `next=`）判定后台**整族路由真实存在**；
`/admin/login` 对匿名者返回完整登录表单，暴露字段名与校验正则（`password` + `totpCode` 六位）。

**但这台后台是壳**：`POST /api/admin/login` 带任意口令返回
`503 {"success":false,"error":"服务未配置"}` —— 管理口令环境变量未注入，登录链在服务端配置层就断了。
所以本条只登记「面暴露 + 指纹泄露」，**不构成访问控制绕过**，定级 low。

## 1. 构建版本 / 运行时长零鉴权泄露
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sS -k --noproxy '*' -A "$UA" -D - 'https://<project>.vercel.app/api/health'
```
实测：
```
HTTP/2 200
content-type: application/json
cache-control: private, no-store

{"status":"ok","version":"7c0d59c759f2","uptimeSeconds":6017,"responseTimeMs":0}
```
复测一次 `uptimeSeconds` 递增 → 证明读的是运行中进程的真实指标（可用来判断实例重启/冷启动时机）。

## 2. 后台路由族零鉴权枚举
```bash
for p in /admin /admin/accounts /admin/orders /admin/products /admin/posts /admin/faqs /admin/feedbacks; do
  curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w "%{http_code} %{size_download} $p\n" "https://<host>$p"
done
```
实测：7 条全部 `307`，`content-length: 15`，`location: /admin/login?next=%2F<path>`。
→ `next=` 参数会**回显请求路径**，所以这 307 同时是「路由存在性 oracle」：不存在的前缀会走框架 404，不会带这种带 next 的 307。

## 3. 双因子登录表单字段（匿名可见）
```bash
curl -sS -k --noproxy '*' -A "$UA" 'https://<host>/admin/login' -o login.html
grep -oE '<input[^>]*name="[^"]*"[^>]*>' login.html
```
实测（200 / 19329B）：
```html
<input id="admin-password" type="password" name="password" placeholder="请输入管理密码">
<input id="admin-totp" inputMode="numeric" name="totpCode" pattern="[0-9]{6}" placeholder="例如 123456">
```
→ 后台是「管理密码 + 6 位 TOTP」双因子；路由、字段名、校验正则全部对匿名者可见，
这对后续「找硬编码 TOTP 种子 / 前端 chunk 反接口契约」是有用前置。

## 4. 从前端 chunk 反管理接口契约
实测可读出两条：
```js
// /app/admin/login/page-<hash>.js
fetch("/api/admin/login",{method:"POST",headers:{"Content-Type":"application/json"},
  body:JSON.stringify({password:e,...totpCode})})
// /app/admin/layout-<hash>.js
<form action="/api/admin/logout" method="POST">
```

## 5. 方法面 + 负控（把「壳」证明出来）
```bash
curl -sS -k --noproxy '*' -A "$UA" -X POST 'https://<host>/api/admin/login' \
  -H 'Content-Type: application/json' --data '{}'
# → 400 / 41B {"success":false,"error":"Invalid input"}

curl -sS -k --noproxy '*' -A "$UA" -X POST 'https://<host>/api/admin/login' \
  -H 'Content-Type: application/json' --data '{"password":"<随机占位串>"}'
# → 503 / 43B {"success":false,"error":"服务未配置"}

curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code}\n' 'https://<host>/api/admin/login'   # 405
curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code}\n' 'https://<host>/api/admin/logout'  # 405
```
`400 Invalid input`（空体）→ 参数解析在跑；`503 服务未配置`（任意口令）→ 服务端配置缺失，
**不是口令错误**。这两态区分很关键：看到 503 就不要继续猜口令（永远不会成功，且容易被当成在爆破）。

## 6. 旁证：CSP 指向真实支付集成
```
content-security-policy: ... form-action 'self' https://openapi.alipay.com
```
说明模板里有支付宝集成，可作为「是否为真实运营站」的参考，但**不能**据此判定归属。

## 判据 / 常见假阴性
- 必须 `--noproxy '*'` 直连 Vercel 边缘；走平台 mitm 代理常被改写或注入质询页。
- 带桌面 Chrome UA；无 UA 或异常 UA 可能拿到质询/403。
- `x-vercel-mitigated: challenge` 出现 → 该 host 被 Vercel Security Checkpoint 拦，
  换同 deployment 的 `<project>.vercel.app` 默认域再试（这是 Vercel 站最常见的一条旁路）。
- 只看 `/admin` 返回 307 不能说明任何权限问题 —— 必须再用「不存在路径的 404」做对照，确认 307 是路由存在而不是全站兜底。

## 归属边界（如实写）
该站与同品牌主站的 deployment id 不同（本例本站 `dpl_FLoPV7ZtdHL91hTVzvhXV6p84YBC`，主站体系另一 deployment、
业务后端在另一 IP），且 `/order` 页订单查询用的是**前端硬编码数组**（页面原文「演示提示：可尝试查询以下订单号」），
博客三篇均为同一日期的通用文案 → 判为「同品牌模板的第三方部署」概率高，**主体归属未核实**，故只按 low 记录面暴露。

## 原始产物
`/tmp/i83261/{q__api_health.bin, adm.bin, adm_app_admin_login_page-27912c42b94a2025.js, q__admin.hdr}`