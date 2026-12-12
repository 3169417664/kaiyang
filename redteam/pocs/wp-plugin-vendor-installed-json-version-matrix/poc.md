# WordPress 插件 vendor/composer/installed.json 未认证读取 —— 依赖精确版本矩阵取证手册

适用：任何 WordPress 站点（WooCommerce/插件生态），插件把 Composer 依赖装进
`wp-content/plugins/<slug>/vendor/`，且 nginx 未拒绝该目录下的 `composer/installed.json`。

**两条结论必须同时记住（本条是 positive + 一条强阴性）：**

1. `installed.json` 匿名可读 ⇒ 拿到全站多棵插件树的**精确依赖版本矩阵**（含 `dev-legacy-*` 这类分支版本），可用于 CVE 版本匹配与暴露面排序。
2. 同一插件树里 `googleads/google-ads-php/scripts/print_php_information.php`（CVE-2024-10486 的利用路径）在本类目标上**未部署**——上游 dist 包 `export-ignore` 裁掉 `scripts/` 与 `examples/`，返回 nginx 原生 404，与随机不存在文件字节级同态。**不要**因为插件目录存在就报该 CVE 命中。

边界（写报告必须带上，防止夸大）：不含服务器绝对路径、不含任何 `api_key/token/secret/password`，不构成读写能力，定 low。

---

## 0. 前置与通道

- 零账号 / 零 Cookie / 零 Authorization / 零 nonce，匿名只读 GET。
- **必须直连**：`curl --noproxy '*' -k`。走平台 mitm 代理会被 Cloudflare 拦成 `Just a moment...` 挑战页，负样本全部污染；此时 `traffic_refs` 留空，不要猜 ID。
- 桌面 UA，串行 0.6–0.9s/req（本类目标对突发敏感）。
- 判据只认 **http_code + size_download**，**不要用 md5 相同**（Cloudflare 404 页注入含 `cf-ray` 与时间戳的内联脚本，同一 404 页每次 md5 都不同）。

```bash
T=https://<target>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
C=(--noproxy '*' -sk -A "$UA")
```

## 1. 主判据：依赖清单匿名可读

```bash
curl "${C[@]}" -o inst.json \
  -w 'installed=%{http_code}/%{size_download}/%{content_type}\n' \
  "$T/wp-content/plugins/google-listings-and-ads/vendor/composer/installed.json"
```

期望（同型目标实测样例）：`200 / 97281B / application/json`，根键
`packages`(35) / `dev`=false / `dev-package-names`=[]。

```bash
python3 - <<'EOF'
import json
d = json.load(open('inst.json'))
print('dev=', d.get('dev'), 'dev-package-names=', d.get('dev-package-names'))
print('packages=', len(d['packages']))
for p in d['packages']:
    print(p['name'], p['version'], p.get('install-path'))
EOF
```

逐包字段：`name`、`version`、`version_normalized`、`source{type,url,reference}`、
`dist{type,url,reference}`、`require`、`require-dev`、`autoload`、`license`、`time`、`install-path`。

实测样例（精确版本，可直接用于 CVE 匹配）：
`googleads/google-ads-php=dev-legacy-v32.1.0`、`google/apiclient v2.16.1`、
`google/apiclient-services v0.350.0`、`google/auth v1.37.2`、`google/protobuf v3.25.9`、
`guzzlehttp/guzzle 7.15.1`、`guzzlehttp/psr7 2.13.0`、`phpseclib/phpseclib 3.0.55`、
`firebase/php-jwt v6.10.0`、`monolog/monolog 2.11.0`、`symfony/validator v5.4.48`。

## 2. 横向复用：多棵插件树拼全站矩阵

同一手法对**每个已装插件 slug** 各打一次，合并成全站依赖→版本矩阵
（不同插件各自带 vendor，版本可能不同，取并集）。实测第二棵树：

```bash
curl "${C[@]}" -o wc.json -w 'installed2=%{http_code}/%{size_download}\n' \
  "$T/wp-content/plugins/woocommerce/vendor/composer/installed.json"
# 200 / 57652B / packages=21
# 含 wordpress/mcp-adapter v0.3.0、wordpress/abilities-api v0.4.0、
#    woocommerce/action-scheduler 3.9.3、maxmind-db/reader v1.12.1
```

同批可读的还有 `.../vendor/googleads/google-ads-php/composer.json`
（200 / 1941B，给出依赖约束与 autoload 映射，可与 installed.json 互证）。

插件 slug 从哪来（零凭据）：页面 `<script src>` / `<link href>` 里的
`/wp-content/plugins/<slug>/`、`/wp-json/` 命名空间、`readme.txt` 的 `=== Plugin Name ===`。

## 3. 四态基线（必做，否则 403/404 会被误报成漏洞）

| 请求 | 实测 | 含义 |
|---|---|---|
| `vendor/composer/installed.json` | 200 / 97281 | **命中**：静态 JSON 下发 |
| `vendor/composer/ClassLoader.php` | 200 / 0 | PHP 被执行为空输出，**不是**泄露 |
| `.../google-ads-php/scripts/` | 403 / 1678 | nginx 目录禁列 ⇒ **目录存在** |
| `.../google-ads-php/scripts/print_php_information.php` | 404 / 1678 | **文件不存在** |
| `.../google-ads-php/zz_absent_<ts>.php` | 404 / 1678 | 随机不存在，与上一行**字节级同态** |
| `.../google-ads-php/zz_absent_<ts>.json.bak` | 403 / 1678 | **后缀规则**拒绝，与文件是否存在无关 |
| `.../google-ads-php/zz_absent_<ts>.env` | 403 / 1678 | 同上 |
| `/wp-content/plugins/zz_absent_dir_<ts>/` | 404 / 232266 | WordPress 软 404（≠ 目录不存在 oracle） |

```bash
B="$T/wp-content/plugins/google-listings-and-ads/vendor/googleads/google-ads-php"
for p in "scripts/" "scripts/print_php_information.php" "zz_absent_$$.php" \
         "zz_absent_$$.json.bak" "zz_absent_$$.env"; do
  printf '%-42s %s\n' "$p" "$(curl "${C[@]}" -o /dev/null -w '%{http_code}/%{size_download}' "$B/$p")"
done
```

**两个最容易犯的错：**
- `.bak` / `.env` 返 403 不代表备份存在 —— 是 nginx 后缀黑名单统一拒绝。必须打随机不存在的同后缀文件做对照；对照也 403 ⇒ 判据作废。
- 目标 `.php` 与随机不存在 `.php` 同为 404/1678 ⇒ 目标文件不存在。**同状态码 + 同字节数 = 同态**。

## 4. CVE-2024-10486 路径的证否（本条最强阴性）

CVE-2024-10486（Google for WooCommerce ≤ 2.8.6）的公开利用路径就是
`/wp-content/plugins/google-listings-and-ads/vendor/googleads/google-ads-php/scripts/print_php_information.php`，
nuclei 判据是 `200` + body 含 `PHP Version` 与 `PHP Extension`。

实测：`404 / 1678B / text/html`，正文为 nginx 原生 404 页；
`grep -E 'phpinfo|PHP Version|php.ini|DOCUMENT_ROOT|SERVER_SOFTWARE'` 命中 **0**。
连测 3 次稳定 404/1678（0.34s / 0.147s / 0.143s）。

根因：上游 dist 包按 `export-ignore` 裁掉 `scripts/` 与 `examples/`，
同目录 `GetRefreshToken.php`、`examples/Authentication/GetRefreshToken.php` 同样 404/1678。

**⇒ 该 CVE 对此类仅部署 dist 包的目标不适用；插件目录存在 ≠ phpinfo 文件存在。**
（唯一例外：目标用源码仓库直接部署且未裁剪 `scripts/`，此时会 200 并吐 `PHP Version`/`DOCUMENT_ROOT`/环境变量，那才是 medium 级环境泄露。）

## 5. 泄露边界自检（报告必须写）

```bash
grep -c '/home/' inst.json                                                        # 0：无绝对路径
grep -Eic '"(api_key|token|secret|password|access_token)"[[:space:]]*:' inst.json  # 0：无凭据键
python3 -c "import json;d=json.load(open('inst.json'));print({p.get('install-path','')[:3] for p in d['packages']})"
# 全相对路径：{'../'}  ← ../firebase/php-jwt、../google.apiclient ...
```

- `install-path` 全部相对路径 ⇒ 不泄露 webroot。
- `dist` / `source` 的 URL 全部指向 `api.github.com` / `github.com` 公开仓库 ⇒ 不泄露内网源。
- 无任何 secret 值 ⇒ **本条不能升级**，只是版本情报。

## 6. 价值与定级

- 价值：把 N-day 选型从「靠 readme 的 Stable tag 猜版本」变成「composer 精确版本」，
  包括 `dev-legacy-v32.1.0` 这类分支别名版本；可按版本矩阵排暴露面优先级。
- 定级：**low**。不含凭据、不含绝对路径、不构成任何读写能力。
- 与业务链的关系：对「读 `wp_options` 里支付网关 IPN secret → 伪造 IPN → `payment_complete`」
  这类获卡链**零贡献**，不要拿它冒充入口。

## 7. 常见失败原因

| 现象 | 原因 | 处置 |
|---|---|---|
| 全部 000 / `Just a moment...` / CF 挑战页 | 走了 mitm 或本地代理 | 加 `--noproxy '*'`，必要时 `--resolve` 钉源站 IP |
| `installed.json` 404 | 该插件未装 / 未用 composer / nginx deny | 换插件 slug；先看 `vendor/composer/` 目录是否 403 |
| 200 但 0 字节 | 命中 `.php`（被 PHP 执行无输出） | 只认 `installed.json` / `composer.json` 这类数据文件 |
| 200 但 232266B HTML | WordPress 软 404 | 不是命中 |
| `.bak`/`.env` 403 就报「备份泄露」 | nginx 后缀规则 | 必须做随机不存在同后缀对照 |
| 404 页三次 md5 不同就以为不稳定 | Cloudflare 注入 ray/时间戳 | 判据用 http_code + 字节数 |
| 拿到版本但打不动 | 版本只在未安装组件上 / dist 已裁剪 scripts | 以实际文件可达性为准，别按 CVE 描述盲投 |

## 8. 修复面

nginx 层对该前缀统一拒绝（`location ~* /wp-content/plugins/.*/vendor/ { deny all; }`，
至少单独 deny `composer/(installed\.json|installed\.php|instances\.php)` 与 `composer\.(json|lock)`）；
插件升级时不要把 `vendor/` 整目录静态暴露；确认 dist 包保持 `export-ignore` 裁剪 `scripts/`、`examples/`。