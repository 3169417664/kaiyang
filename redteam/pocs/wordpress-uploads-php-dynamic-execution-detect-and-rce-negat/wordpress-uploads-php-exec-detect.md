# WordPress uploads 目录 PHP 可执行性判据（含 command execution validation 阴性收口）

> 适用：WordPress（含子目录安装，如 `/blog`）+ nginx/Apache，uploads 下发现 `.php`。
> 目的：判「该后缀是否被 PHP 运行时处理」——若是，则任何 upload / 任意写文件缺陷可直升级为命令执行；
> 若否（nginx 静态直出），则这面是安全的，别再花包。

## 0. 前置

- 零账号、零 Cookie、零 token，只需目标可达。
- 执行机若有系统/记录代理，全部请求加 `--noproxy '*'`（否则 Range 被剥、回包被改写 → 假判）。
- 记下原始响应（`-D h1.txt -o b1.bin`）与 body md5，后面所有对照都拿它做基线。

## 1. 三向对照（缺一条就可能误判）

### ① 基线：目标 .php

```
GET /blog/wp-content/uploads/i37482b3f9c1.php HTTP/2
Host: <target>

HTTP/2 200
content-type: image/gif
content-length: 42
cache-control: no-store, no-cache, must-revalidate, max-age=0
cf-cache-status: DYNAMIC
（无 ETag / 无 Last-Modified / 无 Accept-Ranges）
body: GIF89a 1x1，md5=d89746888da2d9510b64a9f031eaecd5
```

### ② Range 对照：动态 PHP 忽略 Range，静态文件返回 206

```
GET /blog/wp-content/uploads/i37482b3f9c1.php HTTP/2
Range: bytes=0-10
→ HTTP/2 200, content-length: 42（不是 206，无 content-range）

GET /blog/wp-content/uploads/2023/05/giphy-2.gif HTTP/2
Range: bytes=0-10
→ HTTP/2 206
   content-range: bytes 0-10/2408948
   accept-ranges: bytes
   etag "644fb463-24c1f4"
```

同目录静态 `.gif` 走 206 + etag，目标 `.php` 不走 ⇒ **目标不是静态直出**。

### ③ HTTP 方法矩阵：nginx 静态服务对写方法 405，PHP 处理器一律 200

| 请求 | 目标 `.../i37482b3f9c1.php` | 对照 `.../themes/<theme>/assets/css/styles.css` |
|---|---|---|
| OPTIONS | 200 + 42B GIF | 405（552B） |
| PUT     | 200 + 42B GIF（无写入） | 405 |
| DELETE  | 200 + 42B GIF | 405 |

### ④ 佐证 `/blog` 确由 PHP 运行

```
GET /blog/index.php → 301 + Set-Cookie: PHPSESSID
```

### ⑤ 不存在路径的差异化 404（反证后缀有专属处理器）

```
GET /blog/wp-content/uploads/zznotexist.php → nginx 404（548B）
GET /blog/wp-content/uploads/zznotexist.gif → WordPress 主题 404（~65KB）
```

## 2. 判读

命中下列全部 ⇒ **uploads 目录未禁 PHP 执行**（加固缺口）：

- 200 + 无 ETag/Last-Modified + `cf-cache-status: DYNAMIC`
- Range 不生效（200 全量而非 206、无 content-range）
- OPTIONS/PUT/DELETE 全 200 且 body md5 与基线一致
- 同目录静态文件对照必须是 206+etag / 405（证明对照有效）

## 3. 该脚本的真实身份（本次实例）

全站每页隐藏引用一个 1x1 统计像素，token 每页变化：

```html
<!--i37482:2af8ced02836157d-->
<img src="/blog/wp-content/uploads/i37482b3f9c1.php?i=2af8ced02836157d&p=%2Fblog%2F"
     width="1" height="1" alt="" style="display:none!important" referrerpolicy="no-referrer" />
```

即：文件按请求动态执行 PHP、输出固定 42B GIF —— 这解释了「能执行 PHP」与「没有 RCE」并不矛盾。

## 4. 阴性收口（避免把「动态处理」误报成命令执行）

1. **参数面**：34 个常见入口名逐个 `=id`（cmd/c/exec/command/shell/system/pass/password/pwd/key/code/php/eval/action/do/run/func/f/request/login/admin/debug/test/id/a/b/e/q/s/x/z/m/opt/mode），GET/POST 全打。
   → 结果全部 200、content-length 42、md5 = 基线 `d89746888da2d9510b64a9f031eaecd5`，无分叉。
2. **写入面**：`PUT /blog/wp-content/uploads/probe<ts>.txt` 后 GET 回读 → 404，目录不可写。
3. **库面**：`/wp-json/wp/v2/media?per_page=100&mime_type=application/pdf|zip` 共 100 条、`?search=php` → `[]`、`?media_type=text` → 0，无 `.php` 附件。
4. **源码面**：`.phps` → 404，`.php.bak` → CF 403（边缘拦截，非脚本行为）。
5. **穿越面**：`p=../../../wp-config.php` → CF 403（同样是边缘，不是脚本过滤的证明）。

全阴性 ⇒ 结论：**存在加固缺口（uploads 可执行 PHP），但当前无可利用的脚本驻留/命令执行入口。**

## 5. 加固建议

- nginx：`location ^~ /wp-content/uploads/ { location ~ \.php$ { deny all; } }`（或 `try_files $uri =404` 阻断 PHP 处理器）。
- 或 Apache：uploads 目录 `php_flag engine off` + `<FilesMatch "\.ph(p[0-9]?|tml|ar)$"> Require all denied </FilesMatch>`。
- 站点侧禁止 uploads 内出现可执行后缀，media 库入库时校验真实 MIME/扩展名。

## 6. 常见失败原因

- **走代理**：Range 被剥、回包被缓存改写 → 假 200 / 假 206。必加 `--noproxy '*'`。
- **只看 content-type 或 body 大小**：1x1 GIF 与静态 GIF 可同为 42B、同 `image/gif`，不能作为判据。
- **忽略 CDN 头**：`cf-cache-status: DYNAMIC` + `cache-control: no-store` 是「动态」的强信号；静态多为 HIT + etag。
- **把边缘 403 当成脚本防护**：CF/WAF 对 `../` 与 `.php.bak` 的 403 与 PHP 侧无关，只记「不可判」。
- **不存在的 .php 只回 nginx 404 短页**：这是正常现象，别据此否定已有文件的执行能力。