# WordPress /wp-json/ 任意 Origin 反射 (ACAO+ACAC) —— 判定与升级条件

## 结论（先看这里）
WordPress 核心 `rest_send_cors_headers`（wp-includes/rest-api.php）默认行为：

- 对任何 `Origin`（含 `null`、`https://<被攻击域>.evil.co`）**逐字回显** `Access-Control-Allow-Origin`；
- 恒定下发 `Access-Control-Allow-Credentials: true`；
- 恒定下发 `Access-Control-Allow-Methods: OPTIONS, GET, POST, PUT, PATCH, DELETE`；
- 预检恒定放行 `Access-Control-Allow-Headers: Authorization, X-WP-Nonce, Content-Disposition, Content-MD5, Content-Type`；
- 暴露 `X-WP-Total, X-WP-TotalPages, Link`。

因此这三项命中**都不是**漏洞证据。真正决定可利用性的是 **X-WP-Nonce**：
Cookie 认证的 REST 请求若不带有效 nonce，WP 按未登录处理（`401 rest_not_logged_in`）。
攻击者页面拿不到 nonce ⇒ 浏览器虽然会带上 Cookie，也无法读到私有数据。

结论：该配置单独只能算 low/medium 的 CORS 配置缺陷（暴露的仍是本就公开的 REST 数据），
不能写成「跨域读取登录态数据 / 接管后台」。

## 前置条件
- 目标是 WordPress，`/wp-json/` 或 `/?rest_route=/` 可达（CF 等 CDN 前置也照样能测）。
- 执行机有系统代理 / TUN / fake-ip 时：**必须** `curl -sk --noproxy '*'` 直连；
  走代理常被改写或剥离 Origin/CORS 头，这是本类判定最常见的假阴性与假阳性来源。
- 用正常浏览器 UA，单线程、≥1s/请求；CDN 挑战页返回 200+HTML 会把结论带偏。
- 本条目只做 **只读 GET/OPTIONS**。跨源读数据需要受害者浏览器已登录，属利用阶段，不在未授权验证范围内。

## 复现步骤

```bash
T='https://<wp-host>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# ① 主判据：任意 Origin 是否原样回显 + ACAC:true
curl -sk --noproxy '*' -A "$UA" -D - -o /dev/null \
  -H 'Origin: https://evil.example' \
  "$T/wp-json/wp/v2/users"

# ② 对照：后缀伪装域 + null，排除「单点白名单」或缓存偶然
curl -sk --noproxy '*' -A "$UA" -D - -o /dev/null \
  -H 'Origin: https://<wp-host>.evil.co' "$T/wp-json/wp/v2/categories"
curl -sk --noproxy '*' -A "$UA" -D - -o /dev/null \
  -H 'Origin: null' "$T/wp-json/"

# ③ 预检：允许跨域携带 X-WP-Nonce / Authorization（WP 核心常量，非站点自定义）
curl -sk --noproxy '*' -A "$UA" -X OPTIONS -D - -o /dev/null \
  -H 'Origin: https://evil.example' \
  -H 'Access-Control-Request-Method: POST' \
  -H 'Access-Control-Request-Headers: X-WP-Nonce' \
  "$T/wp-json/wp/v2/users"

# ④ 决定性阴性对照 1：无有效 nonce 的 Cookie 认证是否降级为匿名
curl -sk --noproxy '*' -A "$UA" -D - -o body.json \
  -H 'Origin: https://evil.example' \
  -H 'Cookie: wordpress_logged_in_0123456789abcdef=fake' \
  "$T/wp-json/wp/v2/users/me"

# ⑤ 决定性阴性对照 2：匿名能否自取 nonce（通常拿不到）
curl -sk --noproxy '*' -A "$UA" \
  -H 'Origin: https://evil.example' \
  "$T/wp-admin/admin-ajax.php?action=rest-nonce"   # 期望 body: 0

# ⑥ 数据面比对：匿名 200 端点的 body 与无 Origin 基线是否一致
curl -sk --noproxy '*' -A "$UA" "$T/wp-json/wp/v2/users" -o baseline.json
diff baseline.json body_users.json
```

## 判据

| 观察 | 结论 |
|---|---|
| ①②③ 全中，④ 返回 `401 rest_not_logged_in`，⑤ body=0 | CORS 配置缺陷，low/medium，**不可升级** |
| ⑥ 显示带 Origin 时 body 比基线多出非公开数据 | 这是「匿名端点本身泄露」，与 CORS 无关，另立未授权/信息泄露条目 |
| 能拿到有效 X-WP-Nonce（同源 XSS、nonce 打在匿名可读页面/JS 里） | 才可升级为跨源凭据读写，按 High 评 |
| 插件自定义命名空间 `/wp-json/<vendor>/v1/*` 匿名 200 返回业务数据 | 属于插件 `permission_callback` 缺失，另立 unauthorized 条目 |
| 预检 200 但 Simple 请求不回显 / 反之 | 以 Simple 请求为准；预检放行只是必要条件 |

## 常见误判原因
1. 走代理导致 Origin 头被改写、CORS 头被剥离 → 必须 `--noproxy '*'` 复核。
2. 只打 HTML 首页/后台页（不打 `/wp-json/*`）看不到 CORS 头。
3. 把 `/wp-json/wp/v2/users`、`/wp/v2/posts` 这类**本就公开**的 REST 数据当成「跨域窃取」。
4. 把预检回显 `X-WP-Nonce` 当成「站点额外放开了 nonce 通道」—— 这是 WP 核心固定常量。
5. WooCommerce Store API（`/wp-json/wc/store/v1/*`）自带 origin 白名单，通常**不回显**外域，别当成同一个面。
6. CDN/WAF 挑战页返回 200 + HTML，误判为端点可达。

## 实测记录

### news.seagm.com（2026-11-18 00:18–00:30 UTC）

```http
GET /wp-json/wp/v2/users HTTP/2
Host: news.seagm.com
Origin: https://evil.example

HTTP/2 200
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
access-control-allow-methods: OPTIONS, GET, POST, PUT, PATCH, DELETE
access-control-expose-headers: X-WP-Total, X-WP-TotalPages, Link
```

```http
GET /wp-json/wp/v2/categories HTTP/2
Host: news.seagm.com
Origin: https://news.seagm.com.evil.co

HTTP/2 200
access-control-allow-origin: https://news.seagm.com.evil.co
access-control-allow-credentials: true
```

```http
OPTIONS /wp-json/wp/v2/users HTTP/2
Host: news.seagm.com
Origin: https://evil.example
Access-Control-Request-Method: POST
Access-Control-Request-Headers: X-WP-Nonce

HTTP/2 200
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
access-control-allow-headers: Authorization, X-WP-Nonce, Content-Disposition, Content-MD5, Content-Type
```

判定：三项均为 WP 核心默认行为；未取得登录账号、未取到 X-WP-Nonce，
Cookie 认证请求被降级为匿名，跨源读取私有数据未成立 → medium 配置缺陷收口。

### 历史对照（沿用原验证）
- www.mygiftcardsupply.com（WP 7.1.4 + WooCommerce）：`/wp/v2/users` 401 但回显 ACAO+ACAC；
  `/wp-json/mgcs/v1/auth-funnel` 401；Store API / admin-ajax / HTML 页面均不回显外域。
- www.itmo.com（WP 7.1.4）：带伪造 `wordpress_logged_in` Cookie 请求 `/wp/v2/users/me` → 401 `rest_not_logged_in`；
  `/wp-json/wp/v2/settings`、`google-site-kit/v1/core/user/data/{nonces,authentication,permissions}`、
  `wordfence/v1/authenticate` 全部 401；匿名 `admin-ajax.php?action=rest-nonce` → 0。