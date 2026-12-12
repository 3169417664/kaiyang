## 探针矩阵（全部用 GET，先 fake 文件名排除"文件不存在"干扰）

```bash
B=https://target
# 1) 媒体索引（匿名）
curl -sS -D - "$B/wp-json/wp/v2/media?per_page=1" | head -40   # 看 X-WP-Total + source_url/guid
# 2) 第二命名空间等价性：把 source_url 原样拼到站点根
curl -sS -o a -w '%{http_code} %{size_download}\n' "$B/home/user/2026/11/x.gif"
curl -sS -o b -w '%{http_code} %{size_download}\n' "$B/wp-content/uploads/2026/11/x.gif"; md5sum a b
# 3) 目录是否禁列（403=存在, 404=不存在）
for p in /home/user/ /home/user/2026/11/ /home/user/backup/; do
  curl -sS -o /dev/null -w "$p %{http_code}\n" "$B$p"; done
# 4) 拦截规则语义（关键）：用不存在的假名测，不看内容只看状态码
for f in zzz.txt zzz.zip zzz.sql zzz.log zzz.bak zzz.inc zzz.php zzz.php.bak zzz.phps zzz.phtml zzz.php5 zzz.PHP; do
  curl -sS -o /dev/null -w "$f %{http_code}\n" "$B/home/user/$f"; done
#   现象：zzz.php* 全 403（扩展名 deny，与存在性无关）；其余 404（放行但不存在）
#   推论：PHP 源码/备份（含 wp-config.php.bak）读不到；.sql/.zip 若存在可直接下载
# 5) 是否覆盖 WP 文档根
for r in public_html wwwroot htdocs web site www wordpress; do
  curl -sS -o /dev/null -w "$r %{http_code}\n" "$B/home/user/$r/wp-content/themes/<theme>/style.css"; done
# 6) 媒体库里找非图片上传物（可能有 sql/zip 备份）
for mt in text application audio video; do
  curl -sS -D - -o /tmp/m "$B/wp-json/wp/v2/media?media_type=$mt&per_page=20" | grep -i x-wp-total; done
# 7) 备份目录：能 403 说明目录存在；按媒体精确文件名镜像/常见归档名试探，全 404 即"不可列+不可猜"
```

## 判据 / 结论口径
- `.php*` 任意位置 403（含 zzz.php.bak）⇒ 源码层无戏，只能找非 PHP 落地物（.sql/.zip/.log/.bak/.env 等）。
- 目录 403 且文件名不可猜 ⇒ 备份面大概率打不动；不要对 backup 目录做大规模字典（收益低）。
- 若命中任一可读 .sql/.zip/.log ⇒ 立刻取回，grep DB_PASSWORD/AUTH_KEY/token，接 DB 读写或后台链路。
- 证伪条件：在 alias 下读到任一 .php 源码或含密钥的备份文件，即推翻"仅信息泄露"。

## 坑
- 平台若对 wp-config/.bash_history//etc/passwd 类读取有管控（如 D2 敏感信息窃取），命中时按提示停手，不要换编码规避。
- nginx 对 URI 先解码再匹配，%2e%2e 穿越通常被规范化；不要把穿越当主路线。
- 媒体 search=sql/zip 命中大量随机哈希名 jpg（文件名里恰好含 sql/zip），需按 mime_type 过滤，别误判为备份。