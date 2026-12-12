# Next.js /_next/image 在 remotePatterns【空集】时的实测结论（阴性情报）

## 结论
目标 https://a-exchage.com （Next.js + Turbopack，nginx 1.24.0 反代）的 `/_next/image`：
- **不是开放 SSRF**：任何绝对 URL（含目标自身域名）→ `400/30B  "url" parameter is not allowed`
- **也不是可用端口 oracle**：所有相对路径（存在与非存在）→ `400/43B  The requested resource isn't a valid image.`，
  无 404/57 档、无 500/57 档，耗时恒定 0.58–0.66s
  ⇒ 优化器回源的 upstream 对任意路径都返回 2xx（同形软 404），端口/路径二分不成立
- 唯一可用能力：对**真实存在的图片**做缩放（`url=%2Fog.png` → 200/736B image/png，直连原图 993655B）

## 实测数据（task#230 / work 110729，2026-11-12T14:07–14:12Z）
| 请求 | 结果 |
|---|---|
| `?url=%2Fog.png&w=64&q=75` | **200 / 736B / image/png**，PNG 魔数 89 50 4E 47 |
| 直连 `/og.png` | 200 / 993655B / image/png（证明 optimizer 真在服务端取图并缩放） |
| `?url=https%3A%2F%2Fhttpbin.org%2Fimage%2Fpng` | **400 / 30B** `"url" parameter is not allowed` |
| `?url=https%3A%2F%2Fpicsum.photos%2F64`、`https://github.com/favicon.ico` | 400 / 30B（同上） |
| `?url=https%3A%2F%2Fa-exchage.com%2Fog.png`（**自身域名**） | **400 / 30B**（同上）⇒ remotePatterns 是空集，不是「未收紧」 |
| 127.0.0.1:{1,80,443,3000,8000,5432,6379,8080}、localhost:8000 | 全 400 / 30B |
| 0x7f000001 / 127.1 / 0177.0.0.1 / [::ffff:127.0.0.1] / 127.0.0.1.nip.io | 全 400 / 30B |
| `http:/`、`http:///`、`http:\\`、`https://own@127.0.0.1:8000`、`#@`、`?@`、`HtTp://` | 全 400 / 30B |
| `//127.0.0.1:8000/x.png` | 400 / **54B** `"url" parameter cannot be a protocol-relative URL (//)` |
| `file:///etc/passwd` | 400 / **26B** `"url" parameter is invalid` |
| `/%2F127.0.0.1:8000/x.png`（编码双斜杠） | 400 / 43B（不是 30B：未触发 remotePatterns 拒绝，但也没出网二分） |
| 相对路径 `/zzz-nonexistent-p9.txt` `/robots.txt` `/sitemap.xml` `/package.json` `/.env` `/next.config.js` `/openapi.json` `/docs` `/health` `/metrics` | **一律 400 / 43B**，0.58–0.66s |
| 无 url / 空 url | 400 / 27B `"url" parameter is required` |
| w=99999 | 400 / 45B `"w" parameter (width) of 99999 is not allowed` |

## 判据：什么时候直接判死这条路
1. 连**自身域名**的绝对 URL 都 `400/30 not allowed` ⇒ remotePatterns 空集，开放 SSRF 与端口 oracle 双双作废（本条就是）。
2. 所有相对路径都是同一个 400/43「isn't a valid image」且耗时同质 ⇒ 上游软 404，oracle 无判别力。
3. 只有 `200 + image/*` 且体积与源图不同（被缩放）才算 optimizer 真在工作；用它反证「不是被 CDN 缓存糊住」。

## 遗留的观察（可复用）
- `/_next/image` 本身会走 nginx vhost 分发：**带上非主站 Host 头**时该请求被转发到后端 FastAPI，
  返回 `404/22B {"detail":"Not Found"}` 而不是 optimizer 的 JSON。
  ⇒ 说明 image optimizer 与 API 后端共享同一个 nginx server 块，Host 头可改变整条链路的去处（见同靶标 Host 头兜底条目）。
- 「w 超限」和「缺 url」的报错文案与 Next.js 源码一致，可用来确认目标确实是 Next.js 官方 image optimizer 而非自研壳。

## 修复状态
目标已把 `images.remotePatterns` 收紧为空集（只允许 localPatterns 默认同源），本条无利用价值；
相对的残余面是「同源相对路径回源」，但被上游软 404 抵消。