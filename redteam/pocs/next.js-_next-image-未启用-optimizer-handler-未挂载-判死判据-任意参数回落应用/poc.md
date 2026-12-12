# Next.js /_next/image 未启用 → 状态码 oracle 全部不成立（判死判据）

## 0. 一句话
「活优化器」与「handler 未挂载」的差别不在状态码是否 200，而在**对非法参数的反应**：
活优化器一定返回 **400 + 固定文案**（"url" parameter is invalid / is not allowed / 上游状态透传），
未挂载则一律落到应用自己的 **404 页**（body 里能看到 `__NEXT_DATA__` 的 `"page":"/404"`）。

## 1. 判死三步（3 发，间隔 ≥2s，务必 `--noproxy '*'`）
```bash
T=https://<target>; UA="$ARTEX_UA"
# ① 应用与链路活得着（若这里失败，先修链路再谈结论）
curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code}|%{size_download}|%{content_type}\n' "$T/favicon.ico"
curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code}|%{size_download}|%{content_type}\n' "$T/_next/static/chunks/<任一真实chunk>.js"   # 200 + application/javascript ⇒ _next 命名空间通
# ② 核心：真实图片路径走优化器
curl -sk --noproxy '*' -A "$UA" -o b.bin -w '%{http_code}|%{size_download}|%{content_type}\n' \
  "$T/_next/image?url=%2Ffavicon.ico&w=64&q=75"
grep -oE '"page":"[^"]*"' b.bin     # 出现 "page":"/404" ⇒ 已判死
# ③ 决定性反证：活优化器对 w=abc / file:// 必 400，未挂载必 404
curl -sk --noproxy '*' -A "$UA" -o c.bin -w '%{http_code}\n' "$T/_next/image?url=%2Ffavicon.ico&w=abc&q=75"
```
判读：
- ② `404` 且 body 含 `"page":"/404"`、③ 也 `404` ⇒ **未启用，本条路线终止**；
- ② `200 + image/*` 或 `400 + "url" parameter ...` ⇒ 优化器活着，继续按 kb#1162 / kb#1048 走。

## 2. 为什么 404 不能当成「上游 404」（最容易踩的坑）
kb#1162/#1048 的映射表里，`404|57` 代表**上游后端 404**（body 是优化器固定文案）。
但 handler 未挂载时，优化器根本不发 fetch，返回的是 Next 页面路由的 404 —— body 是**整张 HTML 404 页**。
区分方式：
- 看 **Body 大小**：`404|57`（或 43/54/30/26 字节固定文案）vs `404|38647`（整页 HTML）根本不是一个量级；
- 看 **`__NEXT_DATA__` 的 `"page"` 字段**：`"/404"` = 页面路由；
- 看 **Content-Type**：`text/html` vs 优化器文案通常是 `text/plain`/`text/html` 但极短；
- 看 **CF 自有 404 对照**：`/cdn-cgi/<random>` 返回 CF 自建 404（本例 151B，`<title>404 Not Found</title>`），
  与应用 404（38647B，Next 页）不同 ⇒ 说明 38647 是源站应用给的，不是边缘伪造。

## 3. 穷尽的变体（本例全灭，可作阴性清单复用）
相对路径 / 绝对 URL / `//protocol-relative` / `file:///` / `url[]=` / 无参数 / `w=abc` /
POST / OPTIONS / 尾斜杠（308→仍404）/ `%2F` 编码斜杠 / 大小写 `/_NEXT/IMAGE` /
locale 前缀 `/en/_next/image` / `/_vercel/image` / CF `/cdn-cgi/image/width=64/...`（CF 缩放未开通）。

## 4. 根因佐证（低成本、值得一并确认）
- `_buildManifest.js` 里 `__rewrites` 无 `/api/:path*` 反代（本例只有两条 sitemap locale rewrite）⇒ 该 www 站**没有同源 /api 反代**，别再把「www/api/v1 是否与 api 子域同后端」当待验证分支。
- HTML / 主 chunk 中 `_next/image` 出现 0 次，站内图片全外链（S3 / CloudFront / 第三方 CDN）⇒ 前端未用 next/image，优化器自然未启用。
  ```bash
  curl -sk --noproxy '*' -A "$UA" "$T/_next/static/<buildId>/_buildManifest.js" | grep -o '__rewrites:{.*}'
  grep -c '_next/image' home.html
  ```

## 5. 边界
- 本条只否掉「/_next/image 作为 oracle / SSRF 通道」，**不否定**目标本身有 SSRF 或源站可达性问题（换入口继续）。
- 若 `/_next/static/<buildId>/...` 也 404，说明是纯静态导出或 edge runtime，连 buildManifest 都没有，同样在此收手。

## 6. 实测实例
【betterwin.com，task#239 / intent 119619，2026-11-12 20:35–20:38 UTC，35+ 发】
edge `/favicon.ico` → 200/192424 image/x-icon；`/_next/static/chunks/polyfills-42372ed130431b0a.js` → 200/112594 js；
optimizer `url=%2Ffavicon.ico&w=64&q=75` → **404/38647 text/html `"page":"/404"`**；`w=abc`、`file:///etc/passwd`、`url[]=`、无参数、POST、OPTIONS 全 404/38647；
回环 `url=http://127.0.0.1:3000/api/health/`、`http://localhost:3000/`、`http://127.0.0.1:8000/` 全 404/38647（无 400/30、无 500/21 语义）；
`/_vercel/image`、`/cdn-cgi/image/...` 均 404；CF 自有 404 `/cdn-cgi/zzz` → 404/151 对照；
`_buildManifest.js`（9911B）`__rewrites` 仅 sitemap 两条，`_next/image` 在 HTML/chunk 中出现 0 次。
结论：route 未挂载 ⇒ kb#1162 / kb#1048 两条打法在本目标均不适用。