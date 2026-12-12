# Web 缓存欺骗：静态后缀打开 404 壳，把每会话 CSRF token 写进 CDN 边缘缓存

## 前置条件（三条同时满足才成立）

1. 目标在 Cloudflare（或同语义 CDN）之后，边缘对**静态后缀**一律缓存（.css/.js/.ico/.woff/.png…），缓存键只含 host+path(+query)，**不含 Cookie**。
2. 源站对不存在路径返回 404 HTML **应用壳**，且壳内嵌每会话数据（Laravel 常见 `window.settings = {"csrf":"…"}`、`<meta name="csrf-token">`、内联 XSRF-TOKEN）。
3. 源站给这个 404 页下发了可公共缓存头（`Cache-Control: public, max-age=NNNN`），`Vary` 只含 `Accept-Encoding`，没有 `Vary: Cookie` / `private` / `no-store`。

受害者只需是一个**已登录用户**，访问一次构造 URL（链接点击/普通导航即可）；攻击者**不需要任何账号**。

## 复现步骤

### 0) 指纹：确认边缘缓存行为

```bash
curl -sS -D - -o /dev/null \
  -H 'Accept: text/html' \
  'https://<TARGET>/api/v1/<rand>.css'
```

看三点：`cf-cache-status: MISS`、`cache-control: public, max-age=NNNN`、`vary: Accept-Encoding`。
若被 CF 挑战（403 / 托管挑战页），改用 `curl_cffi`（`impersonate="safari17_0"`）或真实浏览器取 Cookie；`/api/*` 前缀通常不被挑战，`/en/*` 这类页面才需要浏览器 TLS 指纹。

### 1) 受害者写入缓存（A 会话）

```bash
curl -sS -D - -o a.html \
  -b 'laravel_session=<A_SESSION>; remember_web_*=<A_REMEMBER>' \
  -H 'Accept: text/html' \
  'https://<TARGET>/api/v1/ty6gyxi9za.css'
```

判据（全部命中）：
- HTTP 404，body 是完整应用壳（本目标约 48KB HTML）
- `cf-cache-status: MISS`
- `cache-control: public, max-age=14400`
- body 中 `grep -o '"csrf":"[^"]*"'` 得到 **A 自己的会话 csrf**，且与 A 的 `/api/v1/access` 返回值一致

### 2) 跨会话取回（无 Cookie 也能拿）

```bash
curl -sS -D - -o anon.html \
  -H 'Accept: text/html' \
  'https://<TARGET>/api/v1/ty6gyxi9za.css'
```

全新 cookie jar（连 `__cf_bm` 都无所谓）。判据：`cf-cache-status: HIT`、`age > 0`、body sha 与步骤 1 一致、里面仍是 A 的 csrf。

### 3) 反向对照（排除"自己回显"误报）

用 B 会话首取**另一个**随机 `<X>.css`（MISS，记录 B 的 csrf），再用 A 会话和匿名各取同一个 URL。
两者都应 `HIT` 且拿到 **B 的 csrf**——缓存回放的是"首个写入者"的会话 token，与读取者身份无关。这条是定性关键。

### 4) 阴性边界（证明泄露上限只有 csrf）

- `GET /api/v1/access`（带受害者会话）→ 200，`cf-cache-status: DYNAMIC`，无 cache-control
- `GET /api/v1/cabinets/digest` → 200，`Cache-Control: no-cache, private`，`DYNAMIC`
- `GET /api/v1/access?x=.css`、`/api/v1/cabinets/digest?x=.css` → 仍 `DYNAMIC`，每次都是本人数据

说明 query 后缀无法把个性化 200 页拉进缓存；404 壳内**没有** uid / email / liveBalance / bearer token。

## 判据

成立 = ① 404 壳 body 含受害者会话的 csrf；② 不同 Cookie 的客户端拿到 `cf-cache-status: HIT` 且 `age > 0`、body 内是同一 csrf；③ 反向（B 写入、A/匿名读）同样成立。

## 失败常见原因

- **`cf-cache-status: DYNAMIC`**：该路径/后缀不走缓存，到此为止。
- **404 页是静态兜底页**：grep 不到 csrf，无泄露。
- **源站设了 `Vary: Cookie`**：缓存键含 Cookie，跨会话必然 MISS。
- **拿到的是 CF 挑战页而非源站 404**：先解决 TLS/JS 指纹（curl_cffi impersonate、或浏览器取 `cf_clearance`）。
- **只发一次就下结论**：必须 MISS→HIT + 不同 Cookie 复取，单次 404/200 不可判定。

## 影响与边界

- 泄露物：每会话 CSRF token（本目标还一并泄露 `fpjsDomain` 等壳内配置）。
- 不泄露：uid、email、liveBalance——200 个性化接口恒 `DYNAMIC`。
- csrf 与 session 绑定：拿 A 的 csrf 配 B 的会话 → 302 拒绝；`laravel_session` 为 `SameSite=Lax`，不能直接当 bearer 凭据。
- 升级路径：需配合目标站内仍做 CSRF token 校验、且 cookie 可被同站上下文携带的场景，才能从"读 token"升级为"代受害者发起写操作"。单靠本缺陷是信息泄露 + CSRF 前置。
- 修复：404 错误页禁止内嵌会话数据；错误页显式 `Cache-Control: no-store/private` 并加 `Vary: Cookie`；CDN 缓存规则排除 `/api/*` 与非 200 状态码。

## 一句话经验

CDN"按后缀缓存"×"错误页带会话数据"×"源站允许公共缓存"三者相乘，就是跨会话 token 泄露；验证必须跨 Cookie 取 HIT，且一定要做反向写入对照。
