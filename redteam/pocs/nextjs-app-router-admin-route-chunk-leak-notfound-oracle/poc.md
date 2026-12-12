# Next.js App Router 后台路由表从公开 chunk 泄露 + notFound() 404 真伪判定

## 结论

两类暴露叠加，构成零凭据的完整后台测绘：

1. **后台路由表匿名可读**：公开静态 chunk `/_next/static/chunks/<hash>.js` 明文列出全部 `/admin/*` 页面路由与 `/api/admin/*` 调用契约，无需字典即可定位订单、用户、支付/充值、库存、券、审计、备份、安全设置等管理面入口。
2. **后台页面被会话闸门主动 `notFound()` 隐藏**：匿名访问 `/admin`、`/admin/login` 等回 HTTP 404，但这是 Next App Router 的「HTML 404」——30KB+、`text/html`、body 含 `<html ... id="__next_error__">` 与 `"digest":"NEXT_HTTP_ERROR_FALLBACK;404"`。它与随机路径的通用兜底（9B `text/plain` `Not Found`）在 Content-Type、体积、md5 三个维度完全可分 ⇒ 后台路由**真实存在**。

两者之间的桥：`/api/admin/<module>` 匿名回 401 + `application/json` + 短 JSON 身份错误（如「请重新登录后台」），说明该 API 真实注册并到达业务鉴权层，不是 Next 的 404 兜底。

## 前置条件

- 目标为 Next.js App Router（Vercel 部署常见）。首页可见 `data-dpl-id="dpl_<...>"` 与 `/_next/static/chunks/` 引用。
- 零账号 / 零 Cookie / 零 Authorization，只需公网 443 可达。
- **必须 `curl -k --noproxy '*'` 直连**：走平台 mitm 代理会改写响应长度或断连，导致体积/md5 判据全部失效（本类目标最常见的假阴性来源）。
- 带桌面 UA，请求串行 ≥1.2s。

## 0. 取构建 ID 与 chunk 清单

```bash
H=https://<TARGET_HOST>
mkdir -p js
curl -sS -k --noproxy '*' -D hdr.txt "$H/" -o home.html
grep -oE 'dpl_[0-9A-Za-z_]+' home.html | sort -u
grep -oE '/_next/static/chunks/[A-Za-z0-9._~/?=&-]+\.js' home.html | sort -u > chunks.txt
```

注意：chunk 路径常带 `?dpl=<id>` query，下载时**连 query 一起带**，否则可能 404 或拿到不同构建版本。

## 1. 主判据一：chunk 里的 admin 路由表与 API 契约

```bash
while read -r p; do
  curl -sS -k --noproxy '*' "$H$p" -o "js/$(basename "${p%%\?*}")"
done < chunks.txt

grep -ohE '"/admin[^"]*"' js/*.js | tr -d '"' | sort -u
grep -ohE '"/api/admin/[^"]*"' js/*.js | sort -u
```

命中形态（真实案例摘录，路由随版本变化，别背清单）：

```
/admin /admin/orders /admin/orders/bulk /admin/users /admin/payments
/admin/recharge-api /admin/recharges /admin/inventory /admin/coupons /admin/audit
/admin/backups /admin/security /admin/security/settings /admin/site /admin/products
/admin/promotions /admin/referrals /admin/agents /admin/agent-isolation
/admin/agent-orders /admin/card-recharge-audits /admin/lucky-draw /admin/mail-logs
/admin/notifications /admin/payment-health /admin/product-option-groups /admin/seo-guides
```

同 chunk 还可见：

```js
fetch("/api/admin/inventory/overview",{credentials:"same-origin",redirect:"error"})
// 且把 [401,403,404] 判为 unauthorized 后停止同步
```

⇒ 前端作者自己就把 401/403/404 当「未登录」，说明设计上后台页面由会话闸门隐藏，不是路由不存在。

## 2. 主判据二：admin API 真实注册

```bash
curl -sS -k --noproxy '*' -D - "$H/api/admin/<module>/overview"
```

期望：

```
HTTP/2 401
content-type: application/json
content-length: <几十字节>
{"error":"请重新登录后台"}
```

判定要点：**JSON 业务错误**而不是 SPA 回落 / Next 404 HTML ⇒ 路由已注册，且已穿过框架层到达业务鉴权中间件。

若换模块仍全 401 同体（含 md5 一致），说明是统一鉴权域，不是单点特例。

## 3. 主判据三：真路由 404 与通用兜底 404 的三维区分（本类最容易判错的地方）

```bash
curl -sS -k --noproxy '*' -D - "$H/admin"       -o admin.html
curl -sS -k --noproxy '*' -D - "$H/admin/login" -o login.html
curl -sS -k --noproxy '*' -D - "$H/admin/orders" -o orders.html
curl -sS -k --noproxy '*' -D - "$H/zzq9x7v3-nonexistent-probe" -o rnd.txt
md5sum admin.html login.html orders.html rnd.txt
```

| 路径 | 状态 | Content-Type | 体积 | body 指纹 |
|---|---|---|---|---|
| `/admin`、`/admin/login`、`/admin/orders` | 404 | text/html | 30KB+（每页略有差异，如 33627 / 33097 / 33815B） | 首部 `<html data-dpl-id=... id="__next_error__">`，尾部 `"digest":"NEXT_HTTP_ERROR_FALLBACK;404"` |
| 随机路径 | 404 | text/plain | 9B 级 | `Not Found` |

结论：**只看状态码会把「被隐藏的后台」误判成「后台不存在」**。必须同时比 Content-Type、体积、md5。三个 admin 路径之间 body 不同（各自渲染了不同 route 的 notFound），也反证它们不是同一个静态兜底页。

## 4. 会话闸门强度旁证（可选，别过度解读）

```bash
for v in "" "x" "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJhZG1pbiJ9.x"; do
  curl -sS -k --noproxy '*' -H "Cookie: <ADMIN_COOKIE_NAME>=$v" \
    -o "tok_$RANDOM.body" -w '%{http_code} %{size_download}\n' \
    "$H/api/admin/<module>/overview"
  sleep 1.5
done
```

命中：三发全 401、body 逐字节相同 ⇒ 不可验签令牌零容忍，无 fail-open 降级。

**边界**：这只证明「坏令牌一律被拒」，不能推出「JWT 签名算法弱/可伪造」。真值（合法会话）未取得时，算法强度结论不闭环，别写成漏洞。

## 5. 品牌 Host 分流旁路（有前置网关时）

若站点前置按**原始未规范化 Host** 分流的品牌闸门，FQDN 尾点（`Host: <domain>.`）常走另一分支：

```bash
curl -sS -k --noproxy '*' -D - -H 'Host: <domain>.' "https://<edge>/" -o dot.html
curl -sS -k --noproxy '*' -D - "https://<domain>/"              -o std.html
```

用响应体积 + `set-cookie` 差异区分分支。但**分支不同则路由注册集不同**：本次尾点分支上 `/api/admin/*` 只回 404 `{"error":"Not found"}`，admin 面在该分支未注册。chunk 泄露与后台结论不要跨 Host 分支套用。

## 6. 危害与后续动作

- 后台功能面与全部管理路径被匿名测绘完成（订单、用户、资金配置、库存、券、审计、备份、安全设置）。
- 后台唯一屏障是 admin 会话校验；页面层 `notFound()` 只是 UI 层隐藏，不是安全边界。
- 下一步应直接打会话校验面：找独立后台登录入口（`/admin/login` 常无表单 → 真登录往往复用主站 `/login` 的 Server Action）、确认会话 Cookie 名、观察签发/校验是否可绕过；**不要**再做一轮目录爆破。

## 常见失败

| 现象 | 原因 |
|---|---|
| chunk 404 或与页面引用不一致 | 漏带 `?dpl=<id>`；构建已轮换，重抓首页 |
| `/admin` 回 200 大页面 | 该站没有闸门，或打到了另一个品牌 Host 分支 |
| 随机路径也回 30KB HTML | 站点自定义了全局 not-found 页 → 体积判据失效，改用 `__next_error__` / `notFound` digest 指纹 |
| admin API 回 404 HTML | 打到前端 vhost 或 Host 分支错误，未落到真正 API |
| 三个 admin 路径体积完全一致且 md5 相同 | 可能是静态兜底页（常见于 CDN 规则），需再看是否含 `NEXT_HTTP_ERROR_FALLBACK` digest |
| 全阴性 | 走了 mitm 代理，响应被改写 |