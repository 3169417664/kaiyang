# WordPress 子目录站点级 wp_head 注入 + 落盘 PHP 持久化取证

> 适用：WordPress 子目录安装（如 `/blog`），页面 HTML 里出现外域 script / Service Worker 注册 / 可疑注释标记。
> 目标：回答两件事 —— (a) 注入在**服务端代码/模板层**还是**文章内容层**？(b) 攻击者是否已**落盘可执行 PHP**（文件系统级持久化）？
> 全程零账号、零 Cookie、只读。执行机有系统/记录代理时全部请求加 `--noproxy '*'`。

## 0. 建立基线

```bash
BASE=https://<host>/blog
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(curl -sS --noproxy '*' -A "$UA")
```

先抓首页，把注入块的「指纹元素」找出来：外域 `<script src>`、`serviceWorker.register(...)`、形如 `<!--i37576-->` 的固定注释标记。

## 1. 全局性采样（至少 6 类页面，字节一致才算全站级）

```bash
"${C[@]}" "$BASE/"                    -o home.html
"${C[@]}" "$BASE/<post-slug>/"        -o post.html
"${C[@]}" "$BASE/news/"               -o cat.html      # 分类归档
"${C[@]}" "$BASE/tag/<tag>/"          -o tag.html      # 标签归档
"${C[@]}" "$BASE/?s=<kw>"             -o search.html   # 搜索结果
"${C[@]}" "$BASE/<not-exist-path>/"   -o err404.html   # WP 404（走主题 404.php）
# 阴性对照（关键）
"${C[@]}" "$BASE/wp-login.php"        -o login.html    # login_head，不走 wp_head
"${C[@]}" "$BASE/feed/"               -o feed.xml      # 非主题渲染
"${C[@]}" "$BASE/sitemap_index.xml"   -o sitemap.xml
```

提取并比对：

```bash
for f in home.html post.html cat.html tag.html search.html err404.html; do
  printf '%-14s %s\n' "$f" "$(grep -o '<script[^>]*src="https\?://[^"]*"[^>]*>' "$f" | md5sum | cut -c1-16)"
done
grep -oE '<!--[A-Za-z0-9]{4,16}-->' home.html | sort -u
grep -oE "serviceWorker\.register\([^)]{0,160}" home.html
```

**判读**：6 类页面命中**同一 md5** 的注入块 ⇒ 挂在全主题渲染路径上（wp_head 钩子或 header/footer 公共模板）；
`wp-login.php` / `feed` / `sitemap` 无块 ⇒ 排除「逐页写内容」这类路径。

> 本例实测：首页/单篇/分类/标签/搜索/404 全部命中同一 300B 块（md5 `53fdaa225672…`），
> 内容为 `<script async src="https://<外部壳域>/js/jquery-3.7.11.slim.min.js"></script>` +
> `<!--i37576-->` + `navigator.serviceWorker.register('/blog/sw37576.php',{scope:'/',updateViaCache:'none'})`；
> `/blog/service-entrance/`（200，含 `form#loginform`，走 login_head）与 feed/sitemap 均无该块。

## 2. 定位到 wp_head 序列（把范围收敛到钩子）

在首页 HTML 里看块的相对位置：若块位于核心 `wp_robots` 输出的 `<meta name="robots" content="...">` **之后**、
SEO 插件注释（如 `<!-- This site is optimized with the Yoast SEO plugin -->`）**之前**，即落在 `wp_head` 序列内。

⇒ 嫌疑落点为 `add_action('wp_head', ...)`：`functions.php`、`mu-plugins/`、被植入的插件；而不是主题 `header.php` 顶/底的手写插入。

## 3. 排除内容层（DB `post_content`）

```bash
"${C[@]}" "$BASE/wp-json/wp/v2/posts?per_page=100&search=<marker>"          # 期望 []
"${C[@]}" "$BASE/wp-json/wp/v2/posts?per_page=100&search=<外部域名>"        # 期望 []
"${C[@]}" "$BASE/wp-json/wp/v2/pages?search=<marker>"                       # 期望 []
"${C[@]}" "$BASE/wp-json/wp/v2/media?search=php"                            # 期望 []
"${C[@]}" "$BASE/wp-json/wp/v2/posts?orderby=modified&order=desc&per_page=5&_fields=id,modified"
```

**判据**：所有 `content.rendered` 检索 0 命中，且最新 `modified` 早于注入外域注册时间 ⇒ 注入不在文章/页面正文。

补充：REST 被禁用时，用 `/blog/?s=<marker>` 搜索页（命中 0）兜底，但解释力弱于 REST，结论里要注明。

## 4. 落盘 PHP 落点确认（两处独立位置）

### 4a. 站点 web 根下的 `.php`

```bash
"${C[@]}" -D - -o body.bin "$BASE/<marker>.php"
"${C[@]}" -D - -o /dev/null "$BASE/<marker>.php?ping=1"
```

**判读**：`?ping=1` 改变了 body/响应头（本例 `200 text/plain` 正体为 `on`，并多出 `x-sw-on: 1`），
说明该文件有逻辑分支 = 真实 PHP 脚本，不是静态直出。SW 文件通常还带 `service-worker-allowed: /`。

### 4b. `wp-content/uploads/` 下的 `.php`

```bash
U="$BASE/wp-content/uploads/<marker><hex>.php"
"${C[@]}" -D - -o /dev/null "$U"
for m in GET HEAD OPTIONS POST PUT DELETE; do
  printf '%-8s ' "$m"; "${C[@]}" -X $m -o /dev/null -w '%{http_code} %{size_download}B\n' "$U"
done
# 三组对照
"${C[@]}" -D - -o /dev/null "$BASE/wp-content/uploads/zznotexist.php"   # nginx 404 短页
printf 'css OPTIONS '; "${C[@]}" -X OPTIONS -o /dev/null -w '%{http_code}\n' "$BASE/wp-content/themes/<theme>/assets/css/styles.css"  # 405
"${C[@]}" -o /dev/null -w '%{http_code} %{size_download}B\n' "$BASE/wp-content/uploads/zznotexist.txt"  # WP 主题 404 大页
```

**判据**：`204 + 0B` 且 GET/HEAD/OPTIONS/POST/PUT/DELETE **同码**（方法无关），而
不存在 `.php` → 404 短页、静态资源写方法 → 405、不存在 `.log/.txt` → WP 主题 404 大页 ⇒
该后缀由 PHP 运行时接管、文件存在于磁盘。

> 本例实测：`/blog/wp-content/uploads/i37576b7e2f9.php` 六种方法全 204/0B；
> 对照不存在 `.php` → 404/146B；静态 CSS 的 OPTIONS/PUT → 405。
> 若 body 始终为同一 1x1 GIF 且 34 个常见参数名全部无分叉，则按「uploads 未禁 PHP 执行的加固缺口」登记，不要拔高成命令执行。

## 5. 媒体库反证（证明未走上传流程）

```bash
"${C[@]}" "$BASE/wp-json/wp/v2/media?search=php"
"${C[@]}" "$BASE/wp-json/wp/v2/media?search=<marker>"
```

`[]` ⇒ 这些 `.php` 不在媒体库，是绕过 WP 上传流程直接写入文件系统（WebShell / 任意写文件能力）。

## 6. 时间线交叉

- `posts?orderby=modified&order=desc` 最新 `modified`
- `media?orderby=date&order=desc` 最新
- sitemap `lastmod`
- 注入外域 RDAP `registration` 事件

内容最后更新早于注入域注册 ⇒ 注入与文件写入发生在内容冻结之后，可用于划定攻击时间窗。

## 7. 报告口径与修复面

- 影响：注入在服务端模板层 + 两处可执行 PHP 在线 ⇒ 攻击者已获得**服务器文件写 + 代码执行级持久化**；
  若 SW `scope:'/'`，用户访问后所有同源请求（账户、设置、下单/提现）可被拦截改写。
- 修复：grep `functions.php` / `mu-plugins/` / 插件目录定位 `wp_head` 钩子来源，按 mtime 比对主题与插件文件；
  删除 webroot 与 uploads 新增 `.php`；nginx `location ~ \.php$ { deny all; }` 于 uploads；
  轮换 `wp-config.php` 中的 DB 凭据并导出 WP 账号排查横向（接「wp-config 明文 MySQL 凭据 → 备份/内网」条目）。

## 8. 常见假阴性

| 现象 | 原因 |
|---|---|
| 首页干净就下结论 | 注入常只落在子目录（`/blog/`），必须抓列表页 + 详情页 |
| 204 看成 200 / 响应头缺自定义头 | 走了系统代理，必须 `--noproxy '*'` |
| 把 `204 + 0B` 当「文件不存在」 | 必须与不存在路径的 404 短页对照 |
| 用 `wp-login.php` 无注入当反证 | 它走 `login_head`，不走 `wp_head`，无块属正常 |
| 只查 `posts` 就说内容层干净 | `pages` / `media` / 自定义 post type 都要查，并看 `modified` 时间线 |