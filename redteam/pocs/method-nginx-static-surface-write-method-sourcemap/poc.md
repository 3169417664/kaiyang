## 一、写方法/DAV 判定矩阵

对每个「静态前缀」× 「协议形态(https / http+Host)」投：

```
OPTIONS <path>            # 看 Allow 头
TRACE  <path>
PUT    <prefix>/__probe_<rand>.txt     （体 1 字节，绝不用真实文件名）
DELETE <prefix>/__probe_<rand>.txt
MKCOL  <prefix>/__probe_dir_<rand>/
PATCH  <prefix>/__probe_<rand>.txt
PROPPATCH <prefix>/__probe_<rand>.txt  （DAV XML 体）
COPY/MOVE <prefix>/__probe_<rand>.txt  （Destination: 绝对 URL）
POST   <prefix>/
```

判据分级：
- nginx 对静态 location 的非 GET/HEAD 方法 → `405 Not Allowed` + 固定 HTML（常见 552B）+ `Allow` 头为空 ⇒ **无 DAV、不可写**，这就是阴性基线。
- `200/201/204` ⇒ 写入成功（高危，立即只读回读确认字节）。
- `301/302` ⇒ 该 vhost 强制跳转，换 Host 到默认 vhost 重测（`Host: <IP>` 而不是域名，否则会被 301 吃掉，看不到处理层）。
- `404 + JSON {"error":{"message":"Invalid URL (METHOD /path)"}}` ⇒ 请求穿过了 nginx 到达后端应用（Go/Node），说明该前缀不是静态 location，而是后端路由；这本身证明「静态层吃掉请求」的假设不成立。

要点：**必须同时在 443 与 80 各跑一轮，且 80 要分别用 `Host: <域名>` 与 `Host: <IP>` 两次**——域名形态常被 301 到 https，只有 IP 默认 vhost 才暴露真实处理层（本环境 :80 默认 vhost 还泄露 `Server: nginx/1.20.0`，而 :443 隐去版本）。

## 二、source map / 备份包判定

1. 先取真实 chunk 名单（这是唯一可靠的输入源）：
   - Vite：入口 js 里的 `const __vite__mapDeps=(i,m=__vite__mapDeps,d=(m.f||(m.f=["assets/xxx.js",...])))`；懒加载 chunk 在 app-*.js 里 `import("./xxx.js")`；全局 `grep -oE '"[^"]+\.js"'` 兜底。
   - Webpack/rspack：`self.webpackChunk*` / `self.rspackChunk*` push 数组。
2. 对每个真实 chunk 名派生 `+".map"` 投 GET。
3. 判据：
   - `200` + `Content-Type: application/json` 或 body 含 `"version":3` / `sourcesContent` ⇒ **真泄露**，落盘。
   - `404` + 某固定长度 HTML（如 1047B 的 index.html）⇒ SPA 回退页，不是源码。
   - `200` **但** 长度等于入口 index.html 且 Content-Type text/html ⇒ **fallback 假阳性**，绝不能当"文件存在"。
4. 检查 chunk 内是否残留 `//# sourceMappingURL=` —— 为生产环境地图未剥离的证据之一。
5. 备份包：`/dist.zip /build.zip /backup.zip /static.zip /assets.zip /xxx.tar.gz` 逐个 GET，判据是 **zip 魔数 `PK\x03\x04`** 或 gzip `\x1f\x8b`，而不是 HTTP 200。版本库：`/.git/HEAD`（真泄露返回 `ref: refs/heads/xxx`，非 HTML）、`/.git/config`。

## 三、目录枚举的两种形态

- `autoindex on` → `/prefix/` 返回 HTML 列表（含 `<a href>`）。
- `autoindex off` → `/prefix/` 返回 `403 Forbidden`（固定 ~548B），**但 `/prefix/<真实文件名>` 仍 200**。所以目录 403 不等于文件不可读，必须用第一步恢复出的真实文件名去试。

## 四、chunk 内容 grep（若源码/地图到手）

```
sk-[A-Za-z0-9]{20,}
(SESSION_SECRET|SQL_DSN|DATABASE_URL|postgres://|redis://|mysql://)
(AKIA|LTAI|AKID)[A-Za-z0-9]{12,}          # 云 AK
https?://[A-Za-z0-9._-]+(:[0-9]+)?        # 内网/上游地址
```
陷阱：`baseUrl` / `apiKey` / `token` / `password` 绝大多数命中是 **UI 文案与字段名**（如 `apiKey:"渠道 API Key，请求头里自己带上"`、`urlPlaceholder:"例如 http://127.0.0.1:17371"`）。必须看上下文，只认「带真实值的字面量」。

## 五、本环境实测参照（www.v6k.top / 189.24.69.41，2026-11-12）

- 443 与 80 默认 vhost：OPTIONS/TRACE/PUT/DELETE/MKCOL/PATCH/PROPPATCH/COPY/MOVE/POST 全部 405 | 552B，Allow 空 ⇒ 无 DAV。
- 例外：`PUT /v1/media/xxx` → 404 JSON `Invalid URL (PUT /v1/media/xxx)`，响应头 `x-new-api-version: 2026.11.12-ayu-adapter` ⇒ 该前缀是反代到 Go 应用而非静态目录。
- `/assets/` → 200 | 597B | text/html（画布 SPA index.html，且对 `/assets/<任意>` 全回落同一 597B）。
- `/canvas-assets/`、`/static/`、`/static/js/`、`/static/js/async/` → 403 | 548B（autoindex off），但 `/canvas-assets/app-D84exiix.js` 200 | 906585B、`/static/js/async/10044.b952d6dc16.js` 200 | 2807B 可读。
- 全部 13 条 `.js.map` → 404 | 1047B（New API SPA 回退页）；`/dist.zip` 等 5 个备份名 → 200 但 1047B 假阳性；`/.git/HEAD` 404。
- 两份 live chunk 无 sourceMappingURL，grep sk-/SESSION_SECRET/SQL_DSN 零命中，内网地址仅 `127.0.0.1:17371`（插件本地地址占位示例）。

## 六、请求节奏（多出口池环境）

每变体 1 次、间隔 ≥1.8~2.2s、遇非预期异常换出口、总量控制在 80~100 次以内足以覆盖「4 路径 × 2 形态 × 10 方法 + 39 条静态候选」。