# BEpusdt 后台 SPA 静态面：正确取 chunk 名的方法 + 两个源码级判据

## 0. 一句话
`/secure/` 404 是**源码预期**；chunk 文件名**只能**从 release 二进制的 go:embed 表里抽（仓库 `static/secure/` 只有 `.gitignore`）；抽到名后按名直取，404/0B = 该版本不匹配（Gin StaticFS 对存在的文件必返 200+CT），不是被拦。

## 1. 源码判据（决定性的两条）
`app/router/static.go` 全文只有：
```go
template.Must(tmpl.ParseFS(static.Secure, "secure/secure.html"))          // 注册模板名
e.StaticFS("/secure/assets", http.FS(subFS(static.Secure, "secure/assets")))  // 唯一静态挂载
```
全仓无 `GET /secure/`、无 `/secure/index.html` 路由；`app/router/router.go` 里 `secure.html` 仅在 `GET "/"` 且 `sess.Get(conf.AdminSecureK)==true` 时 `ctx.HTML(200,"secure.html",...)` 渲染。
⇒ `GET /secure/` → 404/18B、`GET /secure/index.html` → 404/18B，**不是部署裁剪，也不是后台被藏**。后台 SPA 的唯一静态暴露面就是 `/secure/assets/*`。

## 2. 上游仓库取不到清单的原因
`static/secure/` 在 GitHub 上游只有一个 `.gitignore`（`static/embep.go` 里 `//go:embed secure/*`），dist 是 CI 构建时注入。
⇒ `raw.githubusercontent.com/v03413/BEpusdt/{main,master}/static/secure/index.html` 恒 404（实测两条都 404/14B），别在这条路上耗。

## 3. 正确取法：release 二进制 strings
```bash
# releases 里下 bepusdt（ELF, ~49MB, go:embed 全量打进）
strings -a bepusdt | grep -oE 'secure/assets/js/[A-Za-z0-9._-]+\.js' | sort -u
strings -a bepusdt | grep -oE 'secure/assets/(css|svg|ttf)/[A-Za-z0-9._-]+\.(css|svg|ttf|woff2?)' | sort -u
strings -a bepusdt | grep -oE 'secure/[A-Za-z0-9._-]+\.html?'   # → secure/secure.html
```
v1.23.6 实测抽出 41 个 js 名，典型：`api-C8Oj6px0.js`、`base-BkQtDHTt.js`、`login-C1dXT5XD.js`、`login-form-rnujT0vg.js`、`order-DaHTgywX.js`、`rpc-CCfcPWlI.js`、`security-DlPDRRdg.js`、`wallet-Cq_H0uiY.js`、`finance-DyWpXKlw.js`、`mqtt-BufzL6_c.js`、`notifier-Du068a9-.js`；另有 `secure/assets/svg/snow-BRqJXV9J.svg`、`secure/assets/ttf/AlimamaFangYuanTiVF-Thin-B6XaKOtb.ttf`。同名 css 的 hash 与 js 不同（如 `index-DhDu54Uw.css` vs `index-BXuD40eH.js`），别混用。

## 4. 命中/不命中判据
```bash
curl -sk --noproxy '*' -m 20 -o o -w '%{http_code} %{size_download} %{content_type}\n' \
  "https://<host>/secure/assets/js/<name>"
```
- 200 + `text/javascript` + 非 0B ⇒ 版本对上了，取全文 grep API 前缀/#/ 路由。
- 404 + 0B + 无 CT ⇒ 该构建不含此名（Gin `StaticFS` 对缺文件就是空体 404）。
- 必须先做阳性对照：同实例 `/payment/assets/img/favicon.ico` 应 200/15086B，证明「文件按名可取、只是列举被关」。

## 5. 本实例实测（ai-airdrop.com）
| 项 | 结果 |
|---|---|
| `/secure/assets/` | 200 / 175B，列 `css/ js/ svg/ ttf/` |
| `/secure/assets/js/`、`/css/` | 404 / 0B |
| `/secure/`、`/secure/index.html` | 404 / 18B |
| v1.23.6 的 api/base/index/login 四个名 | 全部 404 / 0B |
| `/payment/assets/img/favicon.ico` | 200 / 15086B（阳性对照成立） |
⇒ 该实例**不是 v1.23.6 构建**（或 secure 前端已换版本）。仓库里还有 v1.24.2/v1.24.3 的 release 包，应抽它们的 embed 清单再比对，而不是继续猜。

## 6. 常见误判
1. 把 `/secure/` 404 当成「后台被裁掉/藏起来」→ 实为源码无此路由。
2. 去 GitHub 仓库翻 `static/secure/` 找 chunk → 只有 `.gitignore`。
3. 见到 404/0B 就判「被 WAF 拦」→ 先跑 favicon 阳性对照；Gin 缺文件就是 0B 404。
4. 把 js 的 hash 套到 css 上 → 两套 hash 独立。