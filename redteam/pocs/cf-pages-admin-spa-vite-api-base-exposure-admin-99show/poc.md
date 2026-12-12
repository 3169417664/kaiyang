# Cloudflare Pages 管理后台 SPA 构建产物泄露管理 API 全契约（admin-99show.pages.dev 实测）

## 0. 结论一句话
`admin-<brand>.pages.dev` 这类运营管理后台被打包成纯静态 SPA 直传 Cloudflare Pages，未做任何产物剥离。匿名 GET 首页 + 3 个 chunk 即可拿到：管理后端 base、`/admin/auth` 全部认证端点（login / profile / verify-2fa / change-password）、后台业务路由表。得到的是「可测试的攻击坐标」，不是越权本身。

## 1. 前置条件
- 能访问公网与 `*.pages.dev`（Cloudflare 边缘，无 WAF 质询）。
- 零凭据：不需要 Cookie / Token / 账号。
- 本机若有系统代理，全部请求加 `--noproxy '*'`，否则可能落到不同 CF 边缘导致指纹不一致。

## 2. 复现步骤（以 admin-99show.pages.dev 为例）

### 2.1 首页指纹：确认是真后台而不是 Pages 兜底页
```bash
curl -s --noproxy '*' -D /tmp/h.txt -o /tmp/b.html https://admin-99show.pages.dev/
head -8 /tmp/h.txt
# 期望：HTTP/2 200 ; server: cloudflare ; content-type: text/html; charset=utf-8
#       content-length 2821 ; md5 5f694618f2b8d066584e56066f704b79
grep -o '<title>[^<]*</title>' /tmp/b.html
# 期望：<title>Hậu đài 99SHOW</title>   —— title 是品牌后台名，非 "Page not found"
grep -o 'src="/assets/[^"]*\.js"' /tmp/b.html
# 期望：<script type="module" crossorigin src="/assets/index-CC87_QtF.js">
```

### 2.2 app-*.js：Vite 内联的环境常量 → 管理后端 base
```bash
curl -s --noproxy '*' -o /tmp/app.js https://admin-99show.pages.dev/assets/app-Cc0R5Vmb.js
cat /tmp/app.js
# 期望（590B，单行）：
# {BASE_URL:`/`,DEV:!1,MODE:`production`,PROD:!0,SSR:!1,
#  VITE_API_URL:`https://99show.apiservice.me`,
#  VITE_APP_NAME:`99SHOW`,VITE_APP_TAGLINE:`Hệ thống Livestream`}
```
Vite 会把 `import.meta.env.VITE_*` 编译期替换成字符串字面量，所以 **前端一旦公开，后端地址就等于公开**。

### 2.3 schemas-*.js：认证契约（登录 / 2FA / 资料 / 改密）
```bash
curl -s --noproxy '*' -o /tmp/schemas.js https://admin-99show.pages.dev/assets/schemas-BBhQtRan.js   # 200 / 127796B
grep -oE '`https?://[^`]+`' /tmp/schemas.js | sort -u | head
# 期望：`https://99show.apiservice.me`
grep -oE '`/admin/[a-zA-Z0-9/{}${}.-]*`' /tmp/schemas.js | sort -u
# 期望：`/admin/auth`  （gr 变量）→ 拼出：
#   POST ${gr}/login        {username, password}
#   GET  ${gr}/profile
#   POST ${gr}/verify-2fa   {username, code, secret}
#   POST ${gr}/change-password
```
关键判据：`verify-2fa` 同时接收 `code` 与 `secret`——说明存在 TOTP 绑定流程，凭据喷洒前要预判第二因子闸门。

### 2.4 api-*.js：后台业务路由（直播资料管理）
```bash
curl -s --noproxy '*' https://admin-99show.pages.dev/assets/api-8BDgMB6w.js   # 200 / 344B
# 期望：n=`/api/admin/live/profile`;
#   get(n,{params})            → 列表/查询
#   get(`${n}/idols`)          → 主播列表
#   patch(`${n}/${encodeURIComponent(id)}`, body) → 编辑
```
路由表另外从 s-main.js 的路由定义可读到后台功能面：
`/sign-in`、`/live/liverooms/`、`/live/profiles/`、`/system/users/`、`/system/ip/`、`/system/site-config/`
→ 直接给出后续 BFLA / 越权读测试的目标清单（重点是 `/system/users/`、`/system/ip/`、`/system/site-config/`）。

### 2.5 归属交叉确认（必做，否则可能把别家后台当成目标资产）
```bash
curl -s --noproxy '*' -o /tmp/brand.html https://99show.pages.dev/          # 200 / 2280B
grep -o 'src="/assets/[^"]*\.js"' /tmp/brand.html
curl -s --noproxy '*' -o /tmp/brand.js https://99show.pages.dev/assets/index-DoQMve0n-1783597509218.js   # 200 / 1535714B
grep -oE 'https://[a-z0-9.-]*apiservice\.me' /tmp/brand.js | sort -u
# 期望：https://99show.apiservice.me
#       https://99kim-tracking.apiservice.me/api/v1/events
grep -oE 'https://(identity|cdn)\.99kim\.llc' /tmp/brand.js | sort -u
grep -o 'client_id[^,}]*' /tmp/brand.js | head -3    # client_id `99kim-live`
```
判据：品牌站（同一运营方的对外门户）与后台引用**同一个后端域** ⇒ 该管理后端属同一运营方，不是第三方托管页面。
DoH 旁证：`99show.apiservice.me` 与 `99kim-tracking.apiservice.me` 解析到同一 CF 区（172.67.150.247 / 104.21.0.128）。

### 2.6 阴性对照（证明不是随手一个 pages 主机都能命中）
```bash
# a) 随机 pages 主机不存在
dig +short admin-zzq9x7randomctl.pages.dev @1.1.1.1   # 期望：空 / DoH Status 3 NXDOMAIN
# b) 后端受保护路由确实要求鉴权（不是全开放）
curl -s -o - -w '\n%{http_code}\n' https://api.99kim.llc/admin/auth/profile
# 期望：401 {"success":false,"message":"Unauthorized","data":null}
# c) 后端路由存在性对照
curl -s https://api.99kim.llc/zzq9x7rand
# 期望：404 {"message":"Cannot GET /zzq9x7rand"}
```

## 3. 同批次对照样本（同模板另一租户）
- `admin-99kim.pages.dev`：200 / 2971B / title `99KIM` / md5 e53514ee…，与已知基线 `99kim-admin.pages.dev` 的 index 逐行 diff 仅 4 个 chunk hash 不同 ⇒ 同一构建模板、不同品牌。
- 其 `app-C1FLKQVt.js` → `VITE_API_URL:`https://api.99kim.llc``；认证端点同为 `/admin/auth/{login,verify-2fa,profile,change-password}`。
- 无关第三方对照：`admin-saas.pages.dev` 为 Next.js「Magnis App」，对 99show / 99kim / siteCode 零命中。

## 4. 判据汇总（满足即成立）
1. 首页 200 且 `<title>` 是品牌后台名（不是 "Page not found"），entry chunk `/assets/index-*.js` 可读；
2. `app-*.js` 命中 `VITE_API_URL` 字面量；
3. `schemas-*.js` 命中 `baseURL` + `/admin/auth` 端点；
4. 品牌站 JS 引用同一后端域（归属坐实）；
5. 随机 pages 主机 NXDOMAIN（排除泛解析误报）。

## 5. 失败 / 常见坑
- **Pages 兜底**：未知路径返回 index.html（200），所以「/random 也 200」不能当漏洞证据，必须用 title + chunk 名判定。
- **hash 漂移**：`app-*.js`、`schemas-*.js`、`api-*.js` 的 hash 随发版变化，先解析 index chunk 里的动态 import 映射或直接枚举 `/assets/` 目录名（不含 hash 的固定 chunk 名往往仍在）。
- **代理干扰**：走平台代理会落到不同 CF 边缘并可能返回缓存旧版，务必 `--noproxy '*'`。
- **Cloudflare Access**：若目标已挂 Zero Trust，会在访问前 302 到 `cloudflareaccess.com`，此时只能拿到 Access 落地页，本手法失效。
- **apiservice.me 域**：只做 DoH 解析，不要在该域上做未授权请求；后端鉴权测试走后续正式环节并留证据。

## 6. 向后利用（本条只到「坐标」为止）
- 口令喷洒：`POST {base}/admin/auth/login {username,password}`，关注是否返回 `need2fa`；
- 2FA 逻辑：`/admin/auth/verify-2fa` 同时收 `username/code/secret`，检查是否可预置 secret、是否对 username 做存在性差分；
- BFLA：`/system/users/`、`/system/ip/`、`/system/site-config/` 对应的 `/api/admin/*` 读接口，用低权 token 与全权 token 做三组差分；
- 业务面：`GET /api/admin/live/profile`、`/api/admin/live/profile/idols`、`PATCH /api/admin/live/profile/{id}`。