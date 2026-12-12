# panel.bet 命名空间里「唯一没挂 Basic 门」的运营管理后台：前端全量可下 + 版本/内部实例名泄露

实例：https://promo-content.panel.bet/ （growth/promo 运营管理面），task#257 / finding_id=4149
同类参考：kb#27798（admin.&lt;平台域&gt; 前端 chunk 零鉴权暴露）、kb#1319（源站裸 IP 无 Host 校验暴露运营后台 SPA）

## 1. 识别信号：同族主机对比是最快的定性手段

```bash
# ① 目标主机：零凭据 200，无 www-authenticate
curl -sk --noproxy '*' -D - "https://promo-content.panel.bet/" -o idx.html
# → HTTP/2 200 / 538B / text/html；响应头**无** www-authenticate；正文是 Vue+Vite SPA 外壳

# ② 同族兄弟主机（adminauth / fraud / admin-test 等 10 个）对照
# → 一律 HTTP xxx + 1688B + `www-authenticate: Basic realm="Restricted Access"`
# ★ 只有 promo-content 是 200 ⇒ 该主机未挂 Basic 门（这就是本条的核心增量）

# ③ 随机主机对照（排除通配兜底）
curl -sk --noproxy '*' "https://nosuch-<rand>.panel.bet/" -w '\n[%{http_code}|%{size_download}]\n'
# → 404 / 19B text/plain "404 page not found"（无 via / 无 x-envoy）⇒ promo-content 是显式配置站点
```

## 2. 未鉴权版本 / 内部实例名

```bash
curl -sk --noproxy '*' "https://promo-content.panel.bet/api/system/version"
# → 200 / 89B application/json
#   {"version":"v0.0.113-01cloud-prod","instance":"admin-growth.growth.prod3","envBar":false}
```
- `instance` 直接暴露**内部环境与实例命名**（admin-growth.growth.prod3），可用于推断同环境其它服务命名规律。
- 阴性对照：`/api`、`/api/system/health`、`/api/auth/me`、`/api/user`、`/api/me`、`/api/system/info`
  → 404 + NestJS 风格 `Cannot GET /...` ⇒ `version` 是**显式开放**的端点，不是通配放行。

## 3. 管理前端源码匿名可下 → 逆出后台路由与 API 契约

```bash
# 壳页里现取主包名（hash 随构建变化，别抄死值）
curl -sk --noproxy '*' "https://promo-content.panel.bet/" | grep -oE 'src="[^"]+"'
# → /assets/index-<hash>.js
curl -sk --noproxy '*' "https://promo-content.panel.bet/assets/index-<hash>.js" -o adm.js

# 按 bundle 内 __vite__mapDeps 的 chunk 表逐个下载路由级 JS（本实例 37 个，全部 200）
# 典型体积：PCreateRule 1,088,629B / types 339,053B / WCreateBannerV4Card 76,987B /
#           WCreateUniversalOfferCard 62,473B / PBannersV4 29,779B
```
逆出的业务面（静态分析，非猜测）：
```
/api/banners-v4, /api/banners-v4/config, /api/banners-v4/bonuses, /api/banners-v4/categories,
/api/banners-v4/upload, /api/banners-v4/excel/import, /api/banners-v4/excel/export/{id},
/api/banners-v4/{id}/duplicate
/api/rules, /api/universal-offers, /api/universal-offers/config
/api/localization/locales, /api/locale-catalog, /api/tenant-features,
/api/system/transfer/domains      ← 域名资产控制面
```
页面组件语义（banner / 优惠 / 规则 创建编辑）⇒ 可确认是**运营管理后台**，不是玩家前台。

## 4. 后端业务 API 有独立鉴权（必须测，否则会夸大结论）

```bash
for p in /api/banners-v4 /api/banners-v4/config /api/rules /api/universal-offers \
         /api/localization/locales /api/tenant-features /api/system/transfer/domains; do
  curl -sk --noproxy '*' "https://promo-content.panel.bet$p" -o /dev/null \
       -w "$p %{http_code} %{size_download}\n"
done
# → 全部 401 / 43B {"message":"Unauthorized","statusCode":401}
```
六档认证载体（垃圾 Bearer / 自建账号的 cdpAuthToken / 该账号的主站会话 Cookie / session-id 作 Bearer / X-Auth / 空 Bearer）
对 `/api/universal-offers` **全部仍 401/43** ⇒ 该后台**不采信主站用户身份**，业务数据未泄露。
★ 这一条决定了定级：只是管理面信息暴露（low），不是未授权访问业务数据（high）。

## 5. 判据 / 证伪条件

- 成立：① 根路径 200 且无 `www-authenticate`（同族其它主机 1688B + Basic 401 作对照）；
  ② `/api/system/version` 200 且含 `instance`；
  ③ `/assets/index-<hash>.js` 200 且能下到 chunk 表。
- 证伪：`/api/system/version` 改回 401/403 或不再含 `instance`；`/assets/index-*.js` 401；任一 `/api/*` 零凭据返回业务 JSON。

## 6. 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 000 / TLS 握手失败 | 走了本机或平台代理；必须 `--noproxy '*'` |
| 401 + 1688B Basic | 打的是同族别的兄弟主机，不是 promo-content |
| 404/19B "404 page not found" | 主机名拼错，落到了通配兜底 |
| 根路径 200 但 chunk 404 | 抄了旧构建的 hash；每次从当前壳页现取 |
| 误判「后台已可进」 | 只看前端 200 没测 `/api/*`；本实例 API 全 401，不能称「取得后台」 |

## 7. 影响与边界（诚实口径）

- 已证实：管理后台**前端源码（含完整运营/域名管理 DTO 与路由契约）**、构建版本 `v0.0.113-01cloud-prod`、
  内部实例名 `admin-growth.growth.prod3` 零凭据可读；且该主机是 panel.bet 族中**唯一完全无 Basic 门**的站点。
- 未证实：未取得任何业务数据或管理会话（API 层独立鉴权 401）。
- 定级 low：信息暴露为主。但 `/api/system/transfer/domains` 的存在说明该后台具备域名资产控制面 ⇒
  一旦拿到任一 growth 后台凭据可直接触达，建议提升该主机监控优先级。